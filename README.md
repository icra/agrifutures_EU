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
| Paràmetres per cultiu | Llibre `cultius_Climes_Kc.xlsx` d’AgriFutures 2100. | [inst/setup.R](inst/setup.R) |

Fonts originals. [GISCO](https://gisco-services.ec.europa.eu/distribution/v2/countries/) · [EUCROPMAP](https://doi.org/10.2905/555e5d1d-1aae-4320-a716-2e6d18aa1e7c) · [BOKU / easyclimate](https://verughub.github.io/easyclimate/) · [Versió de BOKU](https://doi.org/10.6084/m9.figshare.33078053.v1) · [NASA NEX-GDDP-CMIP6](https://www.nccs.nasa.gov/data-collections/nex-gddp-cmip6/) · [SoilGrids a 1 km](https://files.isric.org/soilgrids/latest/data_aggregated/1000m/) · [Profunditat ISRIC](https://data.isric.org/srv/api/records/bfb01655-db81-4571-b6eb-3caae86c037a)

La graella d’àrea equivalent **EPSG:3035, 1 × 1 km** té **4.181.193 cel·les dins la màscara** de GISCO al domini JRC. La cobertura deixa fora les regions ultraperifèriques, incloses les Canàries i les Açores. El model s’executa sobre les cel·les amb superfície de cultiu, clima i sòl disponibles. Els totals inclouen les hectàrees mancants. El blat tou i el blat dur es modelen per separat i s’agreguen com a blat. S’utilitza el perfil de sembra de tardor per al blat i l’ordi perquè el ràster de cultius no distingeix els calendaris de sembra.

### Climatologies i downscaling

Els GeoTIFF mensuals de BOKU proporcionen les mitjanes de temperatura mínima, màxima i mitjana i els totals de precipitació. Per calcular la mínima extrema mensual (TNn), s’agafa el valor més baix de la mínima diària en cada mes de cada any. Les dues climatologies fan la mitjana de cada mes entre els anys del període. Els valors originals de BOKU s’emmagatzemen en centèsimes de grau o de mil·límetre.

Els canvis mensuals de cada model i SSP s’apliquen sobre la referència BOKU. Les temperatures reben una diferència additiva i la precipitació un factor multiplicatiu. Quan la referència del model és inferior a 1 mm, la precipitació s’ajusta amb el canvi absolut. El detall del clima de partida és d’1 km i l’escala del senyal de canvi ve determinada pel model climàtic a 0,25°.

La densitat aparent i la pedregositat es ponderen pel gruix de cada interval fins a 100 cm o fins a la roca si és més superficial. La porositat és `1 − densitat aparent / 2,65`, amb les densitats en g/cm³. La configuració europea passa aquesta porositat com a `dif_theta` a AgriFutures, que la combina amb la profunditat i la pedregositat per calcular la reserva d’aigua del sòl.

## Execució a l’HPC

Executa les ordres des de l’arrel del projecte. Calen R, les biblioteques geoespacials d’R i el paquet local `agrifutures`. `AGRIFUTURES_PACKAGE` i `AGRIFUTURES_CROP_TABLE` permeten indicar les rutes del paquet i del llibre quan no són a les carpetes germanes originals.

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
- `results/geofiles/crop_suitability/` conté les classes 1 (no viable), 2 (viable sense reg) i 3 (viable amb reg). Els ràsters de `results/geofiles/crop_nbr/` contenen les NBR en m³/ha que calcula AgriFutures.
- `results/by_model.csv` i `results/ensemble.csv` recullen els totals per cultiu i escenari i els percentils 25, 50 i 75 entre models. `retained_viable_ha` compta les hectàrees viables ara i en el futur. `new_irrigation_ha` compta el pas de classe 2 a classe 3. Els camps d’NBR indiquen el canvi net de volum i el volum de les hectàrees que passen de secà a reg.

El règim de reg inicial s’infereix per la viabilitat present. La viabilitat amb reg suposa que es pot satisfer la demanda calculada a la cel·la.
