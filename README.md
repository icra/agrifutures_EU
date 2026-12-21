# AgriFutures EU

Adaptació d’AgriFutures 2100 al domini europeu de la UE-27. Estima la viabilitat del **blat, blat de moro, ordi i colza** cartografiats el 2022, el pas de secà a reg i el canvi en les NBR. Manté fixa la distribució dels cultius i reutilitza les funcions d’AgriFutures per a la classificació Papadakis, la viabilitat i les NBR.

Per a cada horitzó, 2050 i 2100, la figura pot tenir quatre files de cultius i tres columnes amb el present, SSP2-4.5 i SSP5-8.5.

## Dades i traçabilitat

| Entrada | Font i període | Adquisició |
|---|---|---|
| Àrea d’estudi | GISCO 2024 a escala 1:1.000.000. Estats membres de la UE-27 al domini europeu del mapa de cultius. | [inst/download_geography.R](inst/download_geography.R) |
| Cultius | EUCROPMAP 2022 del JRC, a 10 m. Es compten els píxels de cada classe per cel·la d’1 km. | [inst/download_geography.R](inst/download_geography.R) |
| Referència i present | BOKU / easyclimate, a 30 segons d’arc. Normals mensuals de 1971–2000 i 1991–2020. | [inst/download_observed.R](inst/download_observed.R) |
| Històric dels models i projeccions | NASA NEX-GDDP-CMIP6 v2.0, diari a 0,25°. Cinc models i els mateixos membres per a la referència 1971–2000 i les projeccions SSP2-4.5 i SSP5-8.5 de 2041–2060 i 2081–2100. | [inst/download_cmip6.R](inst/download_cmip6.R) |
| Sòls | ISRIC SoilGrids a 1 km per a pedregositat i densitat aparent. Profunditat fins a la roca a 250 m, limitada a 200 cm. | [inst/download_soil.R](inst/download_soil.R) |
| Paràmetres per cultiu | Quatre perfils fusionats amb el criteri i les variants d’origen documentats al llibre. | [inst/cultius_Climes_Kc_fusionats.xlsx](inst/cultius_Climes_Kc_fusionats.xlsx) |

Fonts originals. [GISCO](https://gisco-services.ec.europa.eu/distribution/v2/countries/) · [EUCROPMAP](https://doi.org/10.2905/555e5d1d-1aae-4320-a716-2e6d18aa1e7c) · [BOKU / easyclimate](https://verughub.github.io/easyclimate/) · [Versió de BOKU](https://doi.org/10.6084/m9.figshare.33078053.v1) · [NASA NEX-GDDP-CMIP6](https://www.nccs.nasa.gov/data-collections/nex-gddp-cmip6/) · [SoilGrids a 1 km](https://files.isric.org/soilgrids/latest/data_aggregated/1000m/) · [Profunditat ISRIC](https://data.isric.org/srv/api/records/bfb01655-db81-4571-b6eb-3caae86c037a)

La graella d’àrea equivalent **EPSG:3035, 1 × 1 km** té **4.181.193 cel·les dins la màscara** de GISCO al domini JRC. La cobertura deixa fora les regions ultraperifèriques, incloses les Canàries i les Açores. El model s’executa sobre les cel·les amb superfície de cultiu, clima i sòl disponibles. Els totals inclouen les hectàrees mancants. El perfil d’aptitud del blat cobreix la unió de blat tou i blat dur. La superfície i les NBR es continuen desant per classe original. El perfil fusionat admet cada classe d’hivern, estiu o humitat si alguna variant l’admet i prioritza el secà quan alguna variant hi és apta. Els Kc i altres paràmetres del balanç de reg provenen dels perfils de referència del llibre.

### Climatologies i downscaling

Els GeoTIFF mensuals de BOKU proporcionen les mitjanes de temperatura mínima, màxima i mitjana i els totals de precipitació. Per calcular la mínima extrema mensual (TNn), s’agafa el valor més baix de la mínima diària en cada mes de cada any. Les dues climatologies fan la mitjana de cada mes entre els anys del període. Els valors originals de BOKU s’emmagatzemen en centèsimes de grau o de mil·límetre.

Els canvis mensuals de cada model i SSP s’apliquen sobre la referència BOKU. Les temperatures reben una diferència additiva i la precipitació un factor multiplicatiu. Quan la referència del model és inferior a 1 mm, la precipitació s’ajusta amb el canvi absolut. El detall del clima de partida és d’1 km i l’escala del senyal de canvi ve determinada pel model climàtic a 0,25°.

La densitat aparent i la pedregositat es ponderen pel gruix de cada interval fins a 100 cm o fins a la roca si és més superficial. La porositat és `1 − densitat aparent / 2,65`, amb les densitats en g/cm³. La configuració europea passa aquesta porositat com a `dif_theta` a AgriFutures, que la combina amb la profunditat i la pedregositat per calcular la reserva d’aigua del sòl.

## Execució a l’HPC

Executa les ordres des de l’arrel del projecte. Calen R, les biblioteques geoespacials d’R i el paquet local `agrifutures`, que es pot indicar amb `AGRIFUTURES_PACKAGE`. `targets` llegeix el llibre fusionat inclòs al projecte. Si fas servir `AGRIFUTURES_CROP_TABLE`, indica-hi un llibre amb els quatre perfils fusionats.

```sh
Rscript --vanilla inst/setup.R
Rscript --vanilla inst/smoke_test.R
Rscript --vanilla inst/download_data.R
```

`inst/setup.R` instal·la els paquets d’R que falten a la biblioteca d’usuari si la biblioteca principal és de només lectura. També instal·la el paquet local `agrifutures`. Si el clúster compila els paquets geoespacials des del codi font, carrega abans els mòduls de GDAL, PROJ i GEOS que corresponguin a la versió d’R del clúster.

L’adquisició es fa amb xarxa una vegada i aprofita els fitxers que ja són a `data/`. Es pot fer per grups (`area`, `crops`, `soil`, `observed`, `cmip6`). Per exemple, per preparar únicament l’etapa observada:

```sh
Rscript --vanilla inst/download_data.R area observed
```

Per recuperar un únic NetCDF de CMIP6, indica el nom del fitxer. El descarregador comprova que es pugui obrir i que contingui la variable esperada abans de reutilitzar-lo o substituir-lo.

```sh
Rscript --vanilla inst/download_data.R cmip6 pr_day_GFDL-ESM4_ssp245_r1i1p1f1_gr1_2095_v2.0.nc
```

L’etapa `observed` conserva els originals mensuals de BOKU, que ocupen uns **67 GB**. Els **565 GB** de mínimes diàries es transfereixen al llarg de tota l’adquisició. Per cada any, l’script descarrega l’original diari a l’espai temporal, calcula i comprova les 12 mínimes mensuals i elimina la còpia temporal. Desa el GeoTIFF anual i un CSV amb l’URL i les empremtes MD5 de l’original i del derivat a `data/climate/monthly/boku/`. Si es reprèn l’execució, reutilitza els anys verificats. Conserva aquests derivats, els CSV i els originals mensuals per reproduir les climatologies encara que el servidor actualitzi les dades.

Per defecte es processa **un any alhora** i cada original diari ocupa de l’ordre d’11–12 GB. Reserva espai addicional per als intermedis de Terra, les dades preparades i la resta de fonts. `AGRIFUTURES_OBS_WORKERS` controla quants anys es processen alhora. `AGRIFUTURES_OBS_SCRATCH` indica el directori temporal i, per defecte, s’utilitza el directori temporal d’R, que respecta `TMPDIR` a l’HPC. `AGRIFUTURES_OBS_YEARS=1971:1980` permet processar un bloc d’anys. Els originals diaris que ja són a `data/` es reutilitzen i es conserven. Amb `AGRIFUTURES_PRUNE_OBS_RAW=1` es poden eliminar els originals locals que coincideixin amb l’empremta del fitxer processat, un cop verificat el derivat.

`targets` treballa amb les dades locals. Per a la referència i el present, llegeix les mínimes mensuals preparades i els originals mensuals per calcular les deu combinacions de període i variable. La viabilitat i els totals es calculen per blocs de files. `AGRIFUTURES_TERRA_GB` controla el pressupost de treball que es passa a `terra` per procés i per defecte val 0,75 GB.

Els llançadors d’`inst/` llegeixen el fitxer `.Renviron` de l’arrel encara que els executis amb `Rscript --vanilla`. Si trasllades el projecte a partir del repositori, pots crear el fitxer local amb `cp .Renviron.example .Renviron`. Per ajustar un valor, edita el valor de reserva dins de l’expressió `${VARIABLE:-valor}`. Així les variables exportades des del shell continuen tenint prioritat.

Dins d’una reserva amb un node, el llançador fa servir `crew` amb un procés coordinador. Amb Slurm, detecta `SLURM_CPUS_PER_TASK` i obre fins a 50 workers. Fora d’una reserva fa servir un procés per defecte. Per fixar el nombre, pots descomentar `AGRIFUTURES_WORKERS` al fitxer local o passar-lo a l’ordre. `AGRIFUTURES_OBS_WORKERS` es configura per separat i controla l’espai temporal que requereix l’adquisició de BOKU.

```sh
# Dins d’un node amb 51 CPU reservades
AGRIFUTURES_WORKERS=50 Rscript --vanilla inst/run_hpc.R reference

# Un cop disponibles la resta de fitxers originals
AGRIFUTURES_WORKERS=50 Rscript --vanilla inst/run_hpc.R all
```

## Sortides

- `data/crops/crop_area_ha.tif` conté una banda en hectàrees per classe original de cultiu. R i `terra` compten per blocs els píxels de 10 m de cada classe dins de cada cel·la de la graella d’1 km.
- `data/soil/soil_properties.tif` conté tres bandes amb la profunditat en cm, la porositat com a fracció i la pedregositat en %.
- `data/climate/reference/`, `present/`, `model_normals/` i `projections/` contenen GeoTIFF de dotze bandes, en °C o mm/mes. Les normals dels models es mantenen a la graella d’origen per calcular les anomalies.
- `results/geofiles/crop_suitability/` conté els fitxers amb els prefixos `wheat`, `maize`, `barley` i `rapeseed` per al present i per a cada combinació de model, escenari i horitzó futur. Les classes són 1 (no viable), 2 (viable sense reg) i 3 (viable amb reg). Els ràsters de `results/geofiles/crop_nbr/` contenen les NBR en m³/ha que calcula AgriFutures.
- `results/geofiles/climate_classifications/` conté tres GeoTIFF de Papadakis per al present i per a cada projecció. Els fitxers `winter_type_*`, `summer_type_*` i `humid_regime_*` són els tipus d’hivern, els tipus d’estiu i els règims d’humitat emprats en la viabilitat, a les cel·les amb els cultius estudiats i dades completes. `legend.csv` dona els codis de cada capa i els noms de les classes en català i anglès. Els codis són els mateixos per a tots els escenaris i models.
- `results/average_geofiles/` conté els resums dels cinc models, per escenari i horitzó futur. Cada model amb dades vàlides té el mateix pes a la cel·la.
  - A `crop_suitability/`, els fitxers `*_modal.tif` contenen la classe més votada de cada cultiu, amb el codi 4 per als empats. Els fitxers `*_agreement.tif` tenen les bandes `pct_modal`, `n_models`, un percentatge per classe i `pct_viable`, que suma l’acord de viabilitat en secà i amb reg. Tots dos fan servir els mateixos prefixos en anglès que els GeoTIFF per model.
  - A `crop_nbr/`, cada GeoTIFF té les bandes `nbr_mean`, `n_models`, `nbr_mean_class_3` i `n_models_class_3`. Les mitjanes són en m³/ha. La mitjana condicionada inclou els models amb NBR vàlida que classifiquen la cel·la com a viable amb reg.
  - A `climate_classifications/`, els tipus d’hivern, d’estiu i els règims d’humitat tenen un fitxer `*_modal.tif` i un `*_agreement.tif` amb `pct_modal`, `n_models` i un percentatge per classe. El `legend.csv` de l’ensemble identifica els codis i els empats per a totes les variables categòriques. Les cel·les sense models amb dades es desen com a NoData.
- Els GeoTIFF `wheat_*.tif` de `crop_suitability/` i `blat_*.tif` de `crop_nbr/` uneixen la cobertura del blat tou i del blat dur. A `results/geofiles/` hi ha el present i cada projecció individual. A `results/average_geofiles/` cada model aporta un sol resultat per cel·la als resums de blat.
- `results/by_model.csv` i `results/ensemble.csv` recullen els totals per cultiu i escenari i els percentils 25, 50 i 75 entre models. `retained_viable_ha` compta les hectàrees viables ara i en el futur. `new_irrigation_ha` compta el pas de classe 2 a classe 3. Els camps d’NBR indiquen el canvi net de volum i el volum de les hectàrees que passen de secà a reg.

El règim de reg inicial s’infereix per la viabilitat present. La viabilitat amb reg suposa que es pot satisfer la demanda calculada a la cel·la.
