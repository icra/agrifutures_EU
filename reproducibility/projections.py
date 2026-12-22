"""Reproduce the ensemble results, area transitions and map source grids."""
import numpy as np

from common import (
    BASELINE, CROPS, LATE_HIGH, MODELS, NBR_NAMES, SCENARIOS, Suitability,
    aggregate_5km, criteria_name, grid_path, group_counts, map_grid,
    open_raster, read_raster, write_json,
)


def read_water(grid, geofiles, crop, run, selected):
    directory = geofiles / "crop_nbr"
    if crop != "wheat":
        return read_raster(grid, directory / f"{NBR_NAMES[crop]}_{run}.tif", selected)
    # Both wheat classes have the same model parameters. Their original
    # coverage is disjoint except where the raster cell contains both classes.
    common = read_raster(grid, directory / f"class_211_{run}.tif", selected)
    durum = read_raster(grid, directory / f"class_212_{run}.tif", selected)
    both = np.isfinite(common) & np.isfinite(durum)
    if not np.array_equal(common[both], durum[both]):
        raise ValueError(f"Wheat source strata use different water values for {run}")
    return np.where(np.isfinite(common), common, durum)


def masses(past, future, area, water_past, water_future):
    bins = past.astype(np.int32) * 4 + future
    return [np.bincount(bins, weights=w, minlength=16).reshape(4,4)
            for w in (area, area * water_past, area * water_future)]


def record(model, transition, water_past, water_future):
    retained_water = water_future[3,3] - water_past[3,3]
    from_rainfed = water_future[2,3]
    from_unsuitable = water_future[1,3]
    exit_water = water_past[3,1:3].sum()
    baseline, future = water_past[3,:].sum(), water_future[:,3].sum()
    net = future - baseline
    assert np.isclose(net, retained_water + from_rainfed + from_unsuitable - exit_water, rtol=1e-8, atol=.01)
    return dict(model=model,
                assessed=float(transition.sum()),
                baseline_suitable=float(transition[2:,:].sum()),
                baseline_rainfed=float(transition[2,:].sum()),
                retained_irrigated=float(transition[3,3]),
                retained_water_baseline=float(water_past[3,3]), retained_water_future=float(water_future[3,3]),
                rainfed=float(transition[:,2].sum()), irrigated=float(transition[:,3].sum()),
                loss=float(transition[2:,1].sum()), new_irrigation=float(transition[2,3]),
                gain=float(transition[1,2:].sum()), retained_suitable=float(transition[2:,2:].sum()),
                baseline_water=float(baseline), future_water=float(future), net_water=float(net),
                existing_water_change=float(retained_water),
                entry_from_rainfed=float(from_rainfed), entry_from_unsuitable=float(from_unsuitable),
                exit_water=float(exit_water), exit_to_not_suitable=float(water_past[3,1]),
                exit_to_rainfed=float(water_past[3,2]))


def spread(points):
    return [float(v) for v in np.quantile(points,[0,.25,.5,.75,1])]


def summarize(individual):
    keys = [k for k in individual[0] if k != "model"]
    return dict(individual=individual, stats={k: spread([r[k] for r in individual]) for k in keys},
                retained_pct=spread([100*r["retained_suitable"]/r["baseline_suitable"] for r in individual]))


def run(root, output, geofiles, fused, counts):
    grid = open_raster(grid_path(root))
    suitability = Suitability(grid, geofiles, fused)
    shape, extent = map_grid(grid)
    maps, paired_maps = dict(extent=extent), dict(extent=extent)
    all_results = {sc:{} for sc in SCENARIOS}
    transition_matrices, diagnoses = {}, {}
    summers = {int(r["code"]):r["label_en"] for r in suitability.legend if r["variable"]=="summer_type"}
    warm = next(k for k,v in summers.items() if v.lower()=="warm gossypium")
    for crop in CROPS:
        crop_counts = group_counts(counts,crop)
        occupied = crop_counts > 0
        pixels = crop_counts[occupied]
        area = pixels.astype(np.float64)/100
        row,col = np.nonzero(occupied)
        state, flags = suitability.rules[crop]
        present_signature = suitability.signature(BASELINE,occupied)
        past = state[present_signature]
        past_water = read_water(grid,geofiles,crop,BASELINE,occupied)
        transition_matrices[crop] = {}
        for scenario in SCENARIOS:
            by_model, matrices, diagnostic = [], [], []
            loss_votes = np.zeros(len(area),dtype=np.uint8)
            new_votes = np.zeros_like(loss_votes)
            warm_votes = np.zeros_like(loss_votes)
            warm_only_votes = np.zeros_like(loss_votes)
            if scenario==LATE_HIGH:
                changes = np.full((len(MODELS),len(area)),np.nan,dtype=np.float32)
            for index,model in enumerate(MODELS):
                run_id = f"{scenario}_{model}"
                signature = suitability.signature(run_id,occupied)
                future = state[signature]
                future_water = read_water(grid,geofiles,crop,run_id,occupied)
                complete = (past>0)&(future>0)&np.isfinite(past_water)&np.isfinite(future_water)
                past_p,future_p,area_p = past[complete],future[complete],area[complete]
                matrix,before,after = masses(past_p,future_p,area_p,past_water[complete],future_water[complete])
                by_model.append(record(model,matrix,before,after))
                matrices.append(dict(model=model,transition_ha=matrix[1:,1:].tolist()))
                loss = complete&(past>1)&(future==1)
                new = complete&(past==2)&(future==3)
                loss_votes += loss
                new_votes += new
                if scenario==LATE_HIGH:
                    retained = complete&(past==3)&(future==3)
                    changes[index,retained] = future_water[retained].astype(float)-past_water[retained]
                if crop=="maize":
                    fail = flags[signature]
                    summer = (signature>>4)&15
                    hot = loss&(summer==warm)
                    hot_only = hot&(fail==2)
                    warm_votes += hot
                    warm_only_votes += hot_only
                    fail_area = np.bincount(fail[loss],weights=area[loss],minlength=8)
                    summer_area = np.bincount(summer[loss],weights=area[loss],minlength=16)
                    diagnostic.append(dict(model=model,total_ha=float(area[loss].sum()),
                                           warm_gossypium_ha=float(area[hot].sum()),
                                           warm_gossypium_only_ha=float(area[hot_only].sum()),
                                           criteria_ha={criteria_name(k): float(v) for k,v in enumerate(fail_area) if k and v},
                                           future_summer_ha={s:float(summer_area[k]) for k,s in summers.items() if summer_area[k]}))
            all_results[scenario][crop] = summarize(by_model)
            transition_matrices[crop][scenario] = matrices
            if crop=="maize":
                diagnoses[scenario] = dict(models=diagnostic,consensus_4=dict(
                    loss=float(area[loss_votes>=4].sum()),warm=float(area[warm_votes>=4].sum()),
                    warm_only=float(area[warm_only_votes>=4].sum())))
            if scenario==LATE_HIGH:
                support = np.count_nonzero(np.isfinite(changes),axis=0)
                usable = support>=3
                median = np.nanmedian(changes[:,usable],axis=0)
                weights = aggregate_5km(row[usable],col[usable],area[usable],shape)
                water = aggregate_5km(row[usable],col[usable],area[usable]*median,shape)
                paired_maps[crop+"_change"] = np.divide(water,weights,out=np.full_like(water,np.nan),where=weights>0)
                minimum = np.full(shape[0]*shape[1],6,dtype=np.uint8)
                np.minimum.at(minimum,row[usable]//5*shape[1]+col[usable]//5,support[usable].astype(np.uint8))
                minimum[minimum==6]=0
                paired_maps[crop+"_min_support"] = minimum.reshape(shape)
                for key,votes in (("loss",loss_votes),("new",new_votes)):
                    for n in (3,4,5):
                        exactly=votes==n
                        maps[f"{crop}_{key}_{n}"]=aggregate_5km(row[exactly],col[exactly],area[exactly],shape)
                if crop=="wheat":
                    agreement=new_votes>=4
                    np.savez_compressed(output/"wheat_cells.npz",row=row[agreement],col=col[agreement],pixels=pixels[agreement],
                                        grid_size=crop_counts.shape,geotransform=grid.GetGeoTransform())
            print(f"{crop}: {scenario}",flush=True)

    for scenario,result in all_results.items():
        total=[]
        for i,model in enumerate(MODELS):
            group=[result[c]["individual"][i] for c in CROPS]
            total.append(dict(model=model,**{k:sum(r[k] for r in group) for k in group[0] if k!="model"}))
        result["total"]=summarize(total)
    write_json(output/"projection_metrics.json",all_results)
    write_json(output/"transition_matrices.json",transition_matrices)
    write_json(output/"maize_loss_diagnostics.json",diagnoses)
    np.savez_compressed(output/"agreement.npz",**maps)
    np.savez_compressed(output/"paired_irrigation.npz",**paired_maps)
