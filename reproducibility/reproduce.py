#!/usr/bin/env python3
"""Run the manuscript calculations from AgriFutures_EU model outputs."""
import argparse
from pathlib import Path

import numpy as np

import baseline_validation
import crop_areas
import download_inputs
import figures
import projections
import tables
import verify
import water_stress
from common import ROOT, find_geofiles

STAGES = ("inputs", "areas", "validation", "projections", "wei", "tables", "figures", "verify")


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root",type=Path,default=ROOT,help="AgriFutures_EU root")
    parser.add_argument("--geofiles",type=Path,help="R model GeoTIFF directory; autodetect by default")
    parser.add_argument("--inputs",type=Path,help="DUN, RPG and WEI+ inputs; default: data/article-reproduction")
    parser.add_argument("--output",type=Path,help="Generated files; default: results/article-reproduction")
    parser.add_argument("--fused-profiles",type=Path,help="Override the fused crop workbook used by the R run")
    parser.add_argument("--original-profiles",type=Path,help="Legacy crop workbook, needed to recalculate profile sensitivity")
    parser.add_argument("--use-published-validation",action="store_true",help="Use the aggregate validation CSV already in supplementary-data")
    parser.add_argument("--workers",type=int,default=4,help="Threads for scanning the 10 m crop map")
    parser.add_argument("--stages",nargs="+",choices=STAGES,default=STAGES[1:],
                        help="Steps to run, in order (default: all steps after input acquisition)")
    args=parser.parse_args()
    if args.workers < 1:
        parser.error("--workers must be at least one")
    root=args.root.resolve()
    inputs=(args.inputs or root/"data/article-reproduction").resolve()
    output=(args.output or root/"results/article-reproduction").resolve()
    work=output/"intermediate"
    derived_validation=output/"validation"
    validation=root/"supplementary-data" if args.use_published_validation else derived_validation
    fused=(args.fused_profiles or root/"inst/cultius_Climes_Kc_fusionats.xlsx").resolve()
    original=(args.original_profiles or root/"data/cultius_Climes_Kc.xlsx").resolve()
    work.mkdir(parents=True,exist_ok=True)
    derived_validation.mkdir(parents=True,exist_ok=True)
    figures_dir=output/"figures"
    tables_dir=output/"tables"
    try:
        for stage in args.stages:
            print(f"Stage: {stage}",flush=True)
            if stage=="inputs":
                download_inputs.run(root,inputs,with_validation=not args.use_published_validation)
            elif stage=="areas":
                crop_areas.run(root,work,args.workers)
            elif stage in ("validation","projections"):
                if stage=="validation" and args.use_published_validation:
                    print(f"Using published validation CSV: {validation}",flush=True)
                    continue
                geofiles=args.geofiles.resolve() if args.geofiles else find_geofiles(root)
                counts=np.load(work/"crop_counts_10m.npy",mmap_mode="r")
                if stage=="validation":
                    baseline_validation.run(root,derived_validation,inputs,geofiles,fused,original,counts)
                else:
                    projections.run(root,work,geofiles,fused,counts)
            elif stage=="wei":
                water_stress.run(root,work,inputs)
            elif stage=="tables":
                tables.run(work,validation,tables_dir)
            elif stage=="figures":
                figures.run(root,work,figures_dir)
            elif stage=="verify":
                verify.run(root,work,validation,tables_dir,figures_dir)
    except FileNotFoundError as e:
        parser.exit(1,f"Missing input: {e}. See reproducibility/README.md.\n")
    print(output,flush=True)


if __name__=="__main__":
    main()
