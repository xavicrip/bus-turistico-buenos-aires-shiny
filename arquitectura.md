# Arquitectura — Bus Turístico de Buenos Aires (R Shiny)

Este documento describe cómo está construida la aplicación que recrea el Bus Turístico de Buenos Aires: qué partes la componen, cómo se procesan los datos y cómo se mide su calidad.

## 1. Visión general

Es una aplicación **cliente-servidor** construida con **R Shiny**:

- **Cliente.** El navegador muestra la interfaz (bslib/Bootstrap 5) y el mapa Leaflet, y se comunica con el servidor por WebSocket.
- **Servidor.** Un proceso de R ejecuta la lógica reactiva y el ETL, y evalúa la calidad de los datos.
- **Datos.** Dos fuentes de datos abiertos: un CSV de paradas y un shapefile de recorridos. El ETL las limpia y las guarda en `data/procesado/`.

```mermaid
flowchart LR
    subgraph Cliente["Cliente (navegador)"]
        UI["UI bslib<br/>Mapa · Paradas · Calidad"]
        LF["Leaflet<br/>teselas OpenStreetMap / CARTO"]
        PL["Plotly<br/>gráfico de araña"]
        DTc["DT<br/>tablas interactivas"]
    end

    subgraph Servidor["Servidor R Shiny"]
        SRV["server()<br/>lógica reactiva"]
        ETL["R/etl.R<br/>Extract · Transform · Load"]
        CAL["R/calidad.R<br/>evaluar_calidad()"]
        CAT["R/catalogos.R<br/>catálogos y umbrales"]
    end

    subgraph Datos["Almacenamiento"]
        SRC[("Fuentes<br/>paradas.csv<br/>recorridos.shp")]
        OUT[("data/procesado/<br/>bus_turistico.rds<br/>CSV · GeoJSON · PNG")]
    end

    EXT["Google Street View<br/>(enlace externo)"]

    UI <-- "WebSocket" --> SRV
    SRV --> LF
    SRV --> PL
    SRV --> DTc
    SRV --> ETL
    ETL --> CAL
    ETL --> CAT
    CAL --> CAT
    SRC --> ETL
    ETL --> OUT
    OUT --> SRV
    UI -. "clic en parada" .-> EXT
```

## 2. Estructura de componentes

| Archivo | Responsabilidad |
|---|---|
| `app.R` | Define la UI (`page_navbar` con 3 pestañas) y el `server()`: mapa, simulación del viaje, tablas y reporte de calidad. |
| `R/catalogos.R` | Constantes: rutas de archivos, umbrales de las reglas, colores, correcciones ortográficas y catálogo de los 48 barrios oficiales con su comuna. |
| `R/etl.R` | Funciones `extraer()`, `transformar_paradas()`, `transformar_recorridos()`, `cargar()`, `ejecutar_etl()` y `obtener_datos()`. |
| `R/calidad.R` | `evaluar_calidad()` para las 6 dimensiones, `comparar_reglas()` y `radar_png()`. |
| `run_etl.R` | Ejecuta el ETL desde la consola, sin levantar la app. |

```mermaid
flowchart TB
    APP["app.R"]
    RUN["run_etl.R"]
    subgraph R["R/ (Shiny lo carga automáticamente)"]
        CAT["catalogos.R"]
        ETL["etl.R"]
        CAL["calidad.R"]
    end

    APP -- "obtener_datos()<br/>ejecutar_etl()" --> ETL
    RUN -- "source() + ejecutar_etl()" --> ETL
    ETL -- "evaluar_calidad()<br/>comparar_reglas()<br/>radar_png()" --> CAL
    ETL --> CAT
    CAL --> CAT
    APP --> CAT
```

## 3. Proceso ETL

El ETL mide la calidad **dos veces** con las mismas reglas: sobre los datos crudos y sobre los transformados. Así el "antes" y el "después" son directamente comparables.

```mermaid
flowchart TD
    A1[/"bus_turistico_paradas.csv<br/>(UTF-8 con BOM, geometría WKT)"/] --> E
    A2[/"bus_turistico_recorridos.shp<br/>(MULTILINESTRING, WGS84)"/] --> E

    E["EXTRACT<br/>extraer()"] --> TR["transformar_recorridos()<br/>make_valid · CRS 4326 · color · longitud_km"]
    E --> PC["preparar_crudo()<br/>parsea WKT sin limpiar"]
    PC --> QA["evaluar_calidad()<br/>ANTES"]
    TR --> QA

    E --> T["TRANSFORM<br/>transformar_paradas()"]
    TR --> T

    subgraph Pasos["Pasos de transformación"]
        direction TB
        T1["1. Normaliza textos<br/>trim, espacios dobles, vacíos a NA"]
        T2["2. Unicidad por id"]
        T3["3. WKT a lon/lat<br/>descarta coordenadas fuera de CABA"]
        T4["4. Valida recorrido contra la capa de rutas"]
        T5["5. Separa orden y nombre<br/>corrige errores ortográficos"]
        T6["6. Variante principal/alternativa<br/>días Lun-Vie / Sáb-Dom"]
        T7["7. Barrio oficial y comuna coherente"]
        T8["8. Imputa atractivos faltantes (con marca)"]
        T9["9. Derivados: distancia a ruta,<br/>Street View, fecha_fuente, fecha_etl"]
        T1 --> T2 --> T3 --> T4 --> T5 --> T6 --> T7 --> T8 --> T9
    end

    T --> T1
    T9 --> QD["evaluar_calidad()<br/>DESPUÉS"]
    QA --> CMP["comparar_reglas()"]
    QD --> CMP

    CMP --> L["LOAD<br/>cargar()"]
    T9 --> L
    TR --> L

    L --> O1[("bus_turistico.rds")]
    L --> O2[("paradas_limpias.csv")]
    L --> O3[("recorridos.geojson")]
    L --> O4[("calidad_resumen.csv<br/>calidad_reglas.csv")]
    L --> O5[("calidad_radar.png")]
    L --> O6[("etl_log.txt")]
```

### Caché de la salida

`obtener_datos()` evita reprocesar los datos en cada arranque:

```mermaid
flowchart LR
    S(["Inicio de la app"]) --> Q{"¿Existe bus_turistico.rds<br/>y es más reciente<br/>que las fuentes?"}
    Q -- "Sí" --> R["readRDS()"]
    Q -- "No" --> X["ejecutar_etl()"]
    X --> R2["Resultado en memoria<br/>y en disco"]
    R --> D(["datos() reactiveVal"])
    R2 --> D
    B["Botón 'Re-ejecutar ETL'"] --> X
```

## 4. Modelo de calidad de datos

Cada dimensión agrupa reglas que se evalúan **registro por registro**:

> puntaje de la dimensión = 100 × (verificaciones registro × regla que se cumplen) / (total de verificaciones)

```mermaid
mindmap
  root((Calidad de datos))
    Completitud
      9 campos obligatorios informados
    Unicidad
      id único
      recorrido + orden + variante único
      sin otra parada del recorrido a menos de 5 m
    Temporalidad
      registro con fecha de actualización
      fuente con menos de 365 días
    Veracidad
      coordenadas dentro de CABA
      barrio en el catálogo oficial
      comuna entre 1 y 15
      recorrido existe en la capa de rutas
      parada a 100 m o menos de su ruta
      sin errores ortográficos conocidos
    Precisión
      coordenadas con 6 decimales o más
      parada a 30 m o menos del eje de la ruta
      dirección con altura o intersección
    Consistencia
      nombre con formato NN. Nombre
      textos sin espacios sobrantes
      barrio coherente con su comuna
      secuencia de orden continua
      separador uniforme de atractivos
```

Resultado de la última ejecución (%):

| Dimensión | Antes | Después |
|---|---:|---:|
| Completitud | 99,2 | 100,0 |
| Unicidad | 98,8 | 100,0 |
| Temporalidad | 50,0 | 100,0 |
| Veracidad | 98,1 | 100,0 |
| Precisión | 98,8 | 98,8 |
| Consistencia | 99,3 | 100,0 |

Precisión no llega a 100 % a propósito. Las paradas 16 y 36 están a más de 30 m del eje de su ruta, y no se mueven para no alterar su ubicación real.

## 5. Modelo de datos

Este es el modelo después del ETL. `RECORRIDO.nombre` es la clave que une ambas entidades.

```mermaid
erDiagram
    RECORRIDO ||--o{ PARADA : "tiene"
    BARRIO_CABA ||--o{ PARADA : "ubica"

    RECORRIDO {
        int id_recorrido
        string nombre PK "Recorrido Rojo / Recorrido Amarillo"
        string color
        float longitud_km
        int n_paradas
        geometry geometry "MULTILINESTRING EPSG:4326"
    }

    PARADA {
        int id PK
        string recorrido FK
        int orden
        string nombre "NN. Nombre"
        string nombre_parada
        string variante "principal / alternativa"
        string dias "Todos / Lun-Vie / Sáb-Dom"
        string atractivos "separados por ' - '"
        int n_atractivos
        bool atractivos_imputado
        string direccion
        string barrio FK
        string comuna
        int comuna_num
        float lon
        float lat
        float distancia_ruta_m
        string street_view
        date fecha_fuente
        datetime fecha_etl
    }

    BARRIO_CABA {
        string barrio PK "catálogo oficial, 48 barrios"
        int comuna
    }
```

## 6. Interacción cliente-servidor

### 6.1 Carga inicial y filtros del mapa

```mermaid
sequenceDiagram
    actor U as Usuario
    participant B as Navegador (Shiny JS)
    participant S as Servidor R
    participant D as data/procesado

    U->>B: Abre http://host:puerto
    B->>S: Conexión WebSocket
    S->>D: obtener_datos()
    D-->>S: paradas, recorridos, calidad
    S-->>B: renderLeaflet (mapa base + leyenda)
    S-->>B: leafletProxy: polilíneas + marcadores
    S-->>B: value boxes, tablas DT, araña Plotly

    U->>B: Desmarca "Recorrido Rojo"
    B->>S: input$recorridos
    S->>S: paradas_vis() / rutas_vis()
    S-->>B: leafletProxy: clearGroup + redibujar
```

### 6.2 Simulación del viaje del bus

```mermaid
sequenceDiagram
    actor U as Usuario
    participant B as Navegador
    participant S as Servidor R

    U->>B: Elige recorrido y día, pulsa "Iniciar"
    B->>S: input$tour_play
    S->>S: estado$play = TRUE
    loop Cada N segundos (invalidateLater)
        S->>S: avanzar(1): siguiente parada según el orden
        S-->>B: leafletProxy: mover marcador del bus + flyTo
        S-->>B: tarjeta con la parada actual y la próxima
    end
    U->>B: Clic en una parada del mapa
    B->>S: input$mapa_marker_click
    S->>S: estado$i = índice de la parada
    S-->>B: El bus salta a esa parada
    U->>B: "Google Street View"
    B-->>U: Abre Google Maps en esa coordenada
```

### 6.3 Estados de la simulación

```mermaid
stateDiagram-v2
    [*] --> Detenido
    Detenido --> EnMarcha: Iniciar
    EnMarcha --> Detenido: Pausar
    EnMarcha --> EnMarcha: tick cada N s / avanzar(+1)
    Detenido --> Detenido: anterior o siguiente / avanzar(±1)
    Detenido --> Detenido: clic en parada
    EnMarcha --> EnMarcha: clic en parada
    Detenido --> Reinicio: cambio de recorrido o día
    EnMarcha --> Reinicio: cambio de recorrido o día
    Reinicio --> Detenido: estado$i = 1 (si estaba detenido)
    Reinicio --> EnMarcha: estado$i = 1 (si estaba en marcha)
```

La regla de días es la siguiente. De lunes a viernes se usa la parada principal; sábado y domingo, la alternativa (por ejemplo, `07. Reserva Ecológica`). Las paradas sin alternativa se recorren todos los días.

## 7. Despliegue

```mermaid
flowchart LR
    subgraph Local["Equipo de desarrollo (macOS)"]
        RS["R 4.6<br/>shiny · bslib · leaflet<br/>sf · plotly · DT"]
        APPL["shiny::runApp('.')"]
        RS --> APPL
    end
    NAV["Navegador"] -- "HTTP + WebSocket<br/>127.0.0.1" --> APPL
    NAV -- "teselas" --> OSM["OpenStreetMap / CARTO"]
    NAV -- "enlace" --> GSV["Google Street View"]
```

**Comandos**

```bash
Rscript run_etl.R                                      # solo el ETL y el reporte de calidad
Rscript -e 'shiny::runApp(".", launch.browser = TRUE)' # aplicación completa
```

## 8. Decisiones de diseño

| Decisión | Motivo |
|---|---|
| R Shiny con Leaflet | Un solo lenguaje para el ETL, el análisis y la interfaz. Leaflet dibuja objetos `sf` directamente. |
| OpenStreetMap con enlaces a Street View | Google Maps como mapa base exige una clave de API de pago; los enlaces de Street View no la necesitan. |
| Misma función de calidad antes y después | Garantiza que la comparación de la araña sea justa. |
| Imputación marcada (`atractivos_imputado`) | Mejora la completitud sin ocultar que el dato fue derivado. |
| Variante en lugar de eliminar duplicados | Las dos paradas `07` del Recorrido Rojo son la principal y la de fin de semana, no un error. |
| Caché RDS con verificación de fechas | La app arranca rápido y se reprocesa sola si cambian las fuentes. |
| R base para transformar los datos | Reduce dependencias: solo `sf` para la parte espacial. |
