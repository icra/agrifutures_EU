"""Produce all figures in the manuscript and Supplementary Information."""
import json

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.collections import PatchCollection
from matplotlib.colors import BoundaryNorm, ListedColormap, PowerNorm, TwoSlopeNorm
from matplotlib.patches import Polygon, Rectangle
import numpy as np
from pyproj import Transformer

from common import SCENARIOS


def plot_defaults():
    plt.rcParams.update({
        "font.family": "sans-serif", "font.sans-serif": ["Arial", "Liberation Sans", "DejaVu Sans"],
        "font.size": 9, "axes.labelsize": 9, "axes.titlesize": 10,
        "xtick.labelsize": 8, "ytick.labelsize": 8, "axes.spines.top": False,
        "axes.spines.right": False, "savefig.facecolor": "white",
    })


def country_borders(root):
    mapper=Transformer.from_crs(4326,3035,always_xy=True)
    geo=json.loads((root/"data/area_estudi/CNTR_RG_10M_2024_4326.geojson").read_text(encoding="utf-8"))
    eu=set("AT BE BG CY CZ DE DK EE EL ES FI FR HR HU IE IT LT LU LV MT NL PL PT RO SE SI SK".split())
    borders={True:[],False:[]}
    for feature in geo["features"]:
        geom=feature["geometry"]
        if not geom or geom["type"] not in ("Polygon","MultiPolygon"):
            continue
        polygons=geom["coordinates"] if geom["type"]=="MultiPolygon" else [geom["coordinates"]]
        flag=feature["properties"]["CNTR_ID"] in eu
        for polygon in polygons:
            xy=np.array(polygon[0])[:,:2]
            if len(xy)>=3 and ((-25<=xy[:,0]) & (xy[:,0]<=45) & (30<=xy[:,1]) & (xy[:,1]<=75)).any():
                borders[flag].append(np.column_stack(mapper.transform(xy[:,0],xy[:,1])))

    return borders


def map_frame(ax, borders):
    for flag in (False,True):
        ax.add_collection(PatchCollection([Polygon(v,closed=True) for v in borders[flag]],facecolors="#e9edf0" if flag else "#f7f8f8",
                                           edgecolors="#aebbc4",linewidths=.28,zorder=1))
    ax.set(xlim=(2670000,6480000),ylim=(1360000,5170000),xticks=[],yticks=[])
    ax.set_aspect("equal",adjustable="box")
    for spine in ax.spines.values():
        spine.set_visible(True)
        spine.set(color="#d3dce2",linewidth=.45)


def figure_1(work, out):
    metrics=json.loads((work/"projection_metrics.json").read_text(encoding="utf-8"))
    crops=("wheat","maize","barley")
    scenarios=tuple(SCENARIOS)
    labels=("SSP2-4.5\n2041–2060","SSP5-8.5\n2041–2060","SSP2-4.5\n2081–2100","SSP5-8.5\n2081–2100")
    palette=("#2A6B99","#AA4325","#367560")

    fig,axes=plt.subplots(1,2,figsize=(7.1,3.55),sharey=True)
    for ax,metric,title in zip(axes,("new_irrigation","loss"),("Becomes irrigation-dependent","Loses suitability")):
        ax.yaxis.grid(True,linewidth=.5,color="#E0E5E8")
        ax.set_axisbelow(True)
        for i,crop in enumerate(crops):
            for j,scenario in enumerate(scenarios):
                values=np.array([v[metric] for v in metrics[scenario][crop]["individual"]])/1e6
                center=j+(i-1)*.233
                ax.scatter(center+np.linspace(-.056,.056,len(values)),np.sort(values),s=16,color=palette[i],alpha=.62,zorder=3,linewidths=0)
                median=np.median(values)
                ax.plot([center-.075,center+.075],[median,median],color=palette[i],lw=1.8,zorder=5)
        ax.set(xlim=(-.48,3.48),ylim=(-.12,15),xticks=range(4),xticklabels=labels)
        ax.tick_params(axis="x",length=0,pad=5)
        ax.set_title(title,pad=11)
        ax.axvline(1.5,color="#CCD3DA",lw=.6)
    axes[0].set_ylabel("Area changing class (million ha)")
    fig.text(.032,.93,"a",size=12,weight="bold")
    fig.text(.517,.93,"b",size=12,weight="bold")
    handles=[plt.Line2D([0],[0],color=c,lw=2,marker="o",markersize=4) for c in palette]
    fig.legend(handles,[c.capitalize() for c in crops],loc="lower center",bbox_to_anchor=(.5,.007),frameon=False,ncol=3)
    fig.subplots_adjust(left=.1,bottom=.23,right=.99,top=.88,wspace=.19)
    fig.savefig(out/"figure_1.png",dpi=320)
    plt.close(fig)


def figure_2(root, work, out):
    borders = country_borders(root)
    m=np.load(work/"agreement.npz")
    extent=m["extent"]
    panels=("wheat_new","maize_loss")
    values_by_panel={key: m[key+"_4"]+m[key+"_5"] for key in panels}
    positive=np.concatenate([v[v>0] for v in values_by_panel.values()])
    upper=int(np.ceil(np.quantile(positive,.99)/250))*250
    norm=PowerNorm(.6,vmin=0,vmax=upper)
    fig,axes=plt.subplots(1,2,figsize=(7.1,4.0))
    for i,(ax,key,title) in enumerate(zip(axes,panels,("Wheat becomes irrigation-dependent","Maize becomes unsuitable"))):
        ax.set_facecolor("#F8F9FA")
        for is_eu in (False,True):
            shapes=[Polygon(xy,closed=True) for xy in borders[is_eu]]
            ax.add_collection(PatchCollection(shapes,facecolors="#ECEFF1" if is_eu else "#F5F5F5",
                                edgecolors="#C4CDD3" if is_eu else "#DDE1E4",linewidths=.35,zorder=1))
        values=np.ma.masked_less_equal(values_by_panel[key],0)
        im=ax.imshow(values,extent=extent,origin="upper",cmap="magma_r",norm=norm,interpolation="nearest",zorder=2)
        ax.set_xlim(2600000,6540000); ax.set_ylim(1350000,5340000)
        ax.set_aspect("equal",adjustable="box")
        ax.set_xticks([]); ax.set_yticks([])
        for s in ax.spines.values(): s.set_visible(False)
        ax.set_title(title,pad=7)
        ax.text(.01,.98,chr(97+i),va="top",ha="left",transform=ax.transAxes,fontsize=12,weight="bold")
    fig.subplots_adjust(left=.01,right=.99,top=.92,bottom=.17,wspace=.025)
    cax=fig.add_axes((.27,.116,.46,.026))
    ticks=[0,upper//4,upper//2,upper]
    cb=fig.colorbar(im,cax=cax,orientation="horizontal",ticks=ticks,extend="max")
    cb.outline.set_linewidth(.5)
    cb.set_label("Affected area (ha per 5-km grid cell)",labelpad=2)
    cb.ax.tick_params(length=2)
    fig.savefig(out/"figure_2.png",dpi=330)
    plt.close(fig)


def figure_3(root, work, out):
    d=np.load(work/"wei_wheat_cells.npz")
    summary=json.loads((work/"wei_summary.json").read_text(encoding="utf-8"))
    x0,dx,_,y0,_,dy=d["geotransform"]
    rows,cols=d["grid_size"]
    r,c,cat=d["row"],d["col"],d["classes"]
    crop=np.zeros((rows,cols),dtype=np.uint8)
    crop[r,c]=cat+1
    colors=["#737a85","#167e81","#da8a16","#9f294b"]
    palette=ListedColormap(colors)
    norm=BoundaryNorm([.5,1.5,2.5,3.5,4.5],palette.N)
    extent=(x0,x0+dx*cols,y0+dy*rows,y0)
    all_borders=[xy for group in country_borders(root).values() for xy in group]
    plot_defaults()
    fig=plt.figure(figsize=(7.1,4.95),facecolor="white")
    ax=fig.add_axes((.022,.025,.66,.95))
    ax.set_facecolor("#f8fafb")
    ax.add_collection(PatchCollection([Polygon(v,closed=True) for v in all_borders],
                      facecolors="#eef1f3",edgecolors="#aeb9c2",linewidths=.36,zorder=1))
    ax.imshow(np.ma.masked_equal(crop,0),extent=extent,origin="upper",cmap=palette,norm=norm,interpolation="nearest",zorder=2)
    ax.set(xlim=(min(2550000,x0+dx*c.min()-30000),max(6570000,x0+dx*(c.max()+1)+30000)),
           ylim=(min(1350000,y0+dy*(r.max()+1)-30000),max(5230000,y0+dy*r.min()+30000)),xticks=[],yticks=[])
    ax.set_aspect("equal",adjustable="box")
    for spine in ax.spines.values():
        spine.set(color="#cdd6dd",linewidth=.45)

    side=fig.add_axes((.705,.055,.285,.88))
    side.set_axis_off()
    side.text(0,.962,"April–June WEI+",fontsize=12,fontweight="bold",color="#19313e",va="top")
    side.text(0,.904,"1991–2019",fontsize=9,color="#455b69",va="top")
    legend=[
        ("Recurrent stress",">20% in at least half of years","recurrent",colors[3]),
        ("Occasional stress",">20% in fewer than half of years","occasional",colors[2]),
        ("Never exceeded 20%","≤20% in every available year","no_stress",colors[1]),
        ("Insufficient coverage","Fewer than 24 years or no match","unclassified",colors[0]),
    ]
    for i,(title,description,key,color) in enumerate(legend):
        y=.79-i*.20
        side.add_patch(Rectangle((0,y-.031),.055,.031,facecolor=color,edgecolor="none",transform=side.transAxes))
        side.text(.081,y,title,fontweight="bold",fontsize=9.6,color="#19313e",va="top")
        side.text(.081,y-.055,description,fontsize=8.15,color="#455b69",va="top")
        n=summary[key]
        share=100*n/summary["total"]
        side.text(.081,y-.112,f"{n:,.0f} ha  ({share:.1f}%)",fontsize=9,color="#19313e",va="top")
    fig.savefig(out/"figure_3.png",dpi=420,facecolor="white")
    plt.close(fig)


def supplementary_figures(root, work, out):
    borders=country_borders(root)
    maps=np.load(work/"agreement.npz")
    fig,axes=plt.subplots(2,3,figsize=(8.0,6.65))
    norm=PowerNorm(gamma=.6,vmin=0,vmax=1500)
    for i,crop in enumerate(("wheat","maize")):
        for j,key in enumerate(("majority","core","5")):
            ax=axes[i,j]
            map_frame(ax,borders)
            prefix = crop + ("_new" if crop == "wheat" else "_loss")
            d = maps[f"{prefix}_5"].copy()
            if j < 2:
                d += maps[f"{prefix}_4"]
            if j == 0:
                d += maps[f"{prefix}_3"]
            im=ax.imshow(np.ma.masked_less_equal(d,0),extent=maps["extent"],origin="upper",cmap="magma_r",norm=norm,interpolation="nearest",zorder=2)
            if i==0:
                ax.set_title(("At least 3 of 5 models","At least 4 of 5 models","5 of 5 models")[j],pad=6)
    fig.text(.045,.979,"a   Wheat shifts from rainfed to irrigation-dependent suitability",fontsize=11,weight="bold",va="top")
    fig.text(.045,.51,"b   Maize becomes unsuitable",fontsize=11,weight="bold",va="top")
    fig.subplots_adjust(left=.04,right=.96,top=.901,bottom=.13,wspace=.04,hspace=.22)
    cax=fig.add_axes((.234,.065,.532,.021))
    cb=fig.colorbar(im,cax=cax,orientation="horizontal",ticks=[0,250,750,1500],extend="max")
    cb.set_ticklabels(["0","250","750","≥1,500"])
    cb.set_label("Affected area (ha per 5-km grid cell)",labelpad=3)
    fig.savefig(out/"supplementary_figure_1.png",dpi=300)
    plt.close(fig)

    maps=np.load(work/"paired_irrigation.npz")
    fig,axes=plt.subplots(2,3,figsize=(8.0,6.75))
    limit=4000
    norm=TwoSlopeNorm(vmin=-limit,vcenter=0,vmax=limit)
    support_cmap=ListedColormap(["#a6cee3","#5195b8","#175276"])
    support_norm=BoundaryNorm([2.5,3.5,4.5,5.5],support_cmap.N)
    for j,crop in enumerate(("wheat","barley","maize")):
        top,bot=axes[:,j]
        map_frame(top,borders)
        map_frame(bot,borders)
        top.set_title(crop.capitalize(),pad=7)
        values=maps[f"{crop}_change"]
        rgba_values=np.ma.masked_invalid(np.clip(values,-limit,limit))
        im=top.imshow(rgba_values,extent=maps["extent"],origin="upper",cmap="RdBu_r",norm=norm,interpolation="nearest",zorder=2)
        s=maps[f"{crop}_min_support"]
        support=bot.imshow(np.ma.masked_less_equal(s,0),extent=maps["extent"],origin="upper",cmap=support_cmap,norm=support_norm,interpolation="nearest",zorder=2)
    fig.text(.047,.983,"a   Change in annual irrigation requirement",fontsize=11,weight="bold",va="top")
    fig.text(.047,.514,"b   Minimum number of contributing climate models",fontsize=11,weight="bold",va="top")
    fig.subplots_adjust(left=.04,right=.96,top=.905,bottom=.142,wspace=.04,hspace=.2)
    cax=fig.add_axes((.075,.064,.42,.021))
    cb=fig.colorbar(im,cax=cax,orientation="horizontal",ticks=[-4000,-2000,0,2000,4000],extend="both")
    cb.set_ticklabels(["≤−4,000","−2,000","0","+2,000","≥+4,000"])
    cb.set_label(r"Change in irrigation requirement (m$^{3}$ ha$^{-1}$ yr$^{-1}$)",labelpad=4)
    sax=fig.add_axes((.628,.064,.28,.021))
    sbar=fig.colorbar(support,cax=sax,orientation="horizontal",ticks=[3,4,5])
    sbar.set_label("Minimum model count per 5-km cell",labelpad=4)
    fig.savefig(out/"supplementary_figure_2.png",dpi=300)
    plt.close(fig)

    matrices=json.loads((work/"transition_matrices.json").read_text(encoding="utf-8"))
    scenarios=tuple(SCENARIOS)
    labels=tuple(f"{scenario}\n{period}" for scenario,period in SCENARIOS.values())
    fig,axes=plt.subplots(3,4,figsize=(8.0,6.7))
    color_norm=PowerNorm(.55,vmin=0,vmax=18)
    for i,crop in enumerate(("wheat","barley","maize")):
        for j,scenario in enumerate(scenarios):
            ax=axes[i,j]
            values=np.median([d["transition_ha"] for d in matrices[crop][scenario]],axis=0)/1e6
            im=ax.imshow(values,cmap="Blues",norm=color_norm,aspect="equal")
            ax.set_xticks(range(3),["U","R","I"])
            ax.set_yticks(range(3),["U","R","I"] if j==0 else ["","",""])
            ax.tick_params(length=0,pad=3,labelsize=9)
            for r in range(3):
                for c in range(3):
                    val=values[r,c]
                    label="<0.01" if 0 < val < .005 else f"{val:.2f}"
                    ax.text(c,r,label,ha="center",va="center",fontsize=8,color="white" if color_norm(val)>.63 else "#172533")
            if i==0:
                ax.set_title(labels[j],pad=8)
            if j==0:
                ax.set_ylabel(crop.capitalize(),fontsize=10,labelpad=9,weight="bold")
            for spine in ax.spines.values():
                spine.set_visible(False)
    fig.subplots_adjust(left=.133,right=.98,top=.895,bottom=.16,wspace=.105,hspace=.275)
    fig.text(.51,.105,"Future suitability class",ha="center",fontsize=10)
    fig.text(.015,.515,"Baseline suitability class",rotation=90,va="center",fontsize=10)
    cax=fig.add_axes((.251,.063,.522,.018))
    bar=fig.colorbar(im,cax=cax,ticks=[0,2,5,10,18],orientation="horizontal",extend="max")
    bar.set_label("Median transition area (million ha)",labelpad=3)
    fig.savefig(out/"supplementary_figure_3.png",dpi=300)
    plt.close(fig)

 
def run(root, work, out):
    out.mkdir(parents=True, exist_ok=True)
    plot_defaults()
    figure_1(work, out)
    figure_2(root, work, out)
    figure_3(root, work, out)
    supplementary_figures(root, work, out)
