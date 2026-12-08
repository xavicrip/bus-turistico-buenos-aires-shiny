# Bus Turístico de Buenos Aires — R Shiny

Aplicación cliente-servidor en R Shiny que recrea el Bus Turístico de Buenos Aires. Ofrece:

- Un mapa con los recorridos Rojo y Amarillo y sus 54 paradas.
- Una simulación del viaje del bus, parada por parada.
- Enlaces a Google Street View desde cada parada.
- Un ETL que limpia los datos y un reporte de su calidad en gráfico de araña (Completitud, Unicidad, Temporalidad, Veracidad, Precisión y Consistencia).

![Reporte de calidad](data/procesado/calidad_radar.png)

## Requisitos

R 4.x y los paquetes:

```r
install.packages(c("shiny", "bslib", "leaflet", "sf", "plotly", "DT"))
```

## Uso

```bash
Rscript run_etl.R                                      # ejecuta el ETL y muestra el puntaje de calidad
Rscript -e 'shiny::runApp(".", launch.browser = TRUE)' # levanta la app
```

La arquitectura y los diagramas están en [arquitectura.md](arquitectura.md).

## Datos

- `bus_turistico_paradas.csv`: paradas, con su geometría en formato WKT (WGS84).
- `bus_turistico_recorridos/`: shapefile con el trazado de los recorridos.
- `data/procesado/`: salida del ETL (datos limpios, reporte de calidad y bitácora).
