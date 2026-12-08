# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Proyecto

App cliente-servidor en **R Shiny** (proyecto UTPL) que recrea el Bus Turístico de Buenos Aires: mapa Leaflet con teselas de OpenStreetMap, recorridos, paradas, simulación del viaje parada a parada, enlaces a Google Street View y un reporte de calidad de datos en gráfico de araña (antes y después del ETL).

Paquetes de R: `shiny`, `bslib`, `leaflet`, `sf`, `plotly`, `DT`. Solo se usa R base para transformar datos: no hay `dplyr` ni `readr`.

## Comandos

```bash
Rscript run_etl.R                                      # ejecuta el ETL e imprime el puntaje de calidad
Rscript -e 'shiny::runApp(".", launch.browser = TRUE)' # levanta la app
```

No hay tests ni linter configurados.

## Arquitectura

- `app.R`: UI (`bslib::page_navbar` con las pestañas Mapa, Paradas y Calidad de datos) y servidor. Shiny carga automáticamente todo `R/*.R` antes de `app.R`; `run_etl.R` los carga con `source()`.
- `R/catalogos.R`: rutas de archivos, umbrales de las reglas, colores por recorrido, diccionario `CORRECCIONES_NOMBRE` y catálogo oficial de los 48 barrios con su comuna.
- `R/etl.R`: `extraer()` → `transformar_paradas()` / `transformar_recorridos()` → `cargar()`. `obtener_datos()` reutiliza `data/procesado/bus_turistico.rds` si es más reciente que las fuentes y, si no, vuelve a ejecutar el ETL. La app también puede reejecutarlo con un botón.
- `R/calidad.R`: `evaluar_calidad()` aplica reglas por registro en 6 dimensiones (Completitud, Unicidad, Temporalidad, Veracidad, Precisión y Consistencia). El puntaje de cada dimensión es el % de verificaciones registro × regla que se cumplen.
  - Se aplica dos veces: al crudo (pasado antes por `preparar_crudo()`, que no limpia nada) y al resultado transformado. Por eso cualquier columna nueva que use una regla debe existir en ambas estructuras o tener un valor por defecto.
  - `radar_png()` dibuja la araña estática con R base.
- Salidas en `data/procesado/` (se regeneran; no se editan a mano): el RDS que lee la app, `paradas_limpias.csv`, `recorridos.geojson`, `calidad_resumen.csv`, `calidad_reglas.csv`, `calidad_radar.png` y `etl_log.txt`.

## Datos fuente (no modificar; el ETL corrige en memoria)

- `bus_turistico_paradas.csv`: empieza con BOM UTF-8 (se lee con `fileEncoding = "UTF-8-BOM"`). `geometry` es WKT `POINT (lon lat)` en WGS84. El prefijo `"NN. "` de `nombre` es el orden de la parada dentro de su recorrido.
- `bus_turistico_recorridos/*.shp`: 2 MULTILINESTRING (11 y 10 tramos que forman bucles; `st_line_merge` no los une en una sola línea). Su campo `nombre` coincide con `paradas$recorrido` y es la clave de unión.
- Problemas conocidos que resuelve el ETL:
  - Atractivos vacíos (ids 30, 34, 37 y 47): se imputan desde el nombre de la parada y quedan marcados en `atractivos_imputado`.
  - `"San Nicolas"`: se reemplaza por el nombre oficial `"San Nicolás"`.
  - Errata `"El Atenero"`: se corrige a `"El Ateneo"`.
  - Espacios dobles en `direccion`.
  - Dos paradas `07` en el Recorrido Rojo: no son duplicados. Se distinguen con `variante` (principal/alternativa) y `dias` (Lun-Vie/Sáb-Dom), y la simulación usa una u otra según el día elegido.
- Temporalidad: las fuentes no traen fecha por registro, así que el ETL agrega `fecha_fuente` (fecha de modificación del archivo) y `fecha_etl`.
- Precisión queda en 98,8 % también después del ETL. Las paradas 16 y 36 están a más de 30 m del eje de su ruta, y no se mueven para no alterar su ubicación real.
