# ETL del Bus Turístico de Buenos Aires.
#   Extract   -> lee el CSV de paradas y el shapefile de recorridos.
#   Transform -> limpia, normaliza, imputa y valida (ver `transformar_paradas`).
#   Load      -> guarda los datos limpios y el reporte de calidad en data/procesado/.

extraer <- function(ruta_csv = RUTA_PARADAS_CSV, ruta_shp = RUTA_RECORRIDOS_SHP) {
  paradas <- utils::read.csv(ruta_csv, fileEncoding = "UTF-8-BOM",
                             stringsAsFactors = FALSE, na.strings = character())
  recorridos <- sf::st_read(ruta_shp, quiet = TRUE, options = "ENCODING=UTF-8")
  list(
    paradas = paradas,
    recorridos = recorridos,
    fecha_archivo = as.Date(min(file.mtime(c(ruta_csv, ruta_shp))))
  )
}

# Estructura mínima para poder medir la calidad de los datos crudos sin limpiarlos.
preparar_crudo <- function(p) {
  coords <- parse_wkt_point(p$geometry)
  data.frame(
    id = p$id, nombre = p$nombre, recorrido = p$recorrido, atractivos = p$atractivos,
    direccion = p$direccion, barrio = p$barrio, comuna = p$comuna,
    lon = coords$lon, lat = coords$lat,
    orden = suppressWarnings(as.integer(sub("^(\\d+)\\..*$", "\\1", p$nombre))),
    stringsAsFactors = FALSE
  )
}

transformar_recorridos <- function(r) {
  r <- sf::st_make_valid(r)
  r <- sf::st_transform(r, 4326)
  r$nombre <- gsub("\\s+", " ", trimws(r$nombre))
  r <- r[!duplicated(r$nombre), ]
  r$id_recorrido <- r$id_recorri
  r$id_recorri <- NULL
  r$color <- unname(COLORES_RECORRIDO[r$nombre])
  r$longitud_km <- round(as.numeric(sf::st_length(r)) / 1000, 2)
  r
}

transformar_paradas <- function(crudo, recorridos, fecha_archivo) {
  log <- character()
  anotar <- function(...) log <<- c(log, sprintf(...))
  d <- crudo

  # 1. Normalizar textos: recortar, colapsar espacios, vacíos -> NA.
  campos <- c("nombre", "recorrido", "atractivos", "direccion", "barrio", "comuna", "geometry")
  for (f in campos) {
    x <- as.character(d[[f]])
    limpio <- gsub("\\s+", " ", trimws(x))
    cambios <- sum(!is.na(x) & x != limpio)
    if (cambios > 0) anotar("Espacios sobrantes corregidos en '%s': %d registro(s)", f, cambios)
    limpio[limpio == ""] <- NA
    d[[f]] <- limpio
  }
  d$id <- suppressWarnings(as.integer(d$id))

  # 2. Unicidad por id (se conserva la primera aparición).
  dup <- duplicated(d$id) | is.na(d$id)
  if (any(dup)) anotar("Registros descartados por id nulo o duplicado: %d", sum(dup))
  d <- d[!dup, ]

  # 3. Geometría WKT -> lon/lat numéricos; se descartan coordenadas inválidas o fuera de CABA.
  coords <- parse_wkt_point(d$geometry)
  d$lon <- coords$lon
  d$lat <- coords$lat
  fuera <- is.na(d$lon) | is.na(d$lat) |
    d$lon < CABA_BBOX["xmin"] | d$lon > CABA_BBOX["xmax"] |
    d$lat < CABA_BBOX["ymin"] | d$lat > CABA_BBOX["ymax"]
  if (any(fuera)) anotar("Registros descartados por coordenadas inválidas o fuera de CABA: %d", sum(fuera))
  d <- d[!fuera, ]
  d$geometry <- NULL

  # 4. Recorrido: solo los que existen en la capa de rutas.
  sin_ruta <- !(d$recorrido %in% recorridos$nombre)
  if (any(sin_ruta)) anotar("Registros descartados por recorrido inexistente: %d", sum(sin_ruta))
  d <- d[!sin_ruta, ]

  # 5. Nombre: separar orden y nombre, corregir errores ortográficos conocidos.
  d$orden <- as.integer(sub("^(\\d+)\\..*$", "\\1", d$nombre))
  d$nombre_parada <- sub("^\\d+\\.\\s*", "", d$nombre)
  corregir <- d$nombre_parada %in% names(CORRECCIONES_NOMBRE)
  for (i in which(corregir)) {
    anotar("Nombre corregido (id %d): '%s' -> '%s'", d$id[i], d$nombre_parada[i],
           CORRECCIONES_NOMBRE[[d$nombre_parada[i]]])
    d$nombre_parada[i] <- CORRECCIONES_NOMBRE[[d$nombre_parada[i]]]
  }

  # 6. Variante: dos paradas con el mismo orden en un recorrido no son un duplicado
  #    si una es la alternativa de fin de semana.
  d$variante <- ifelse(grepl("\\(alternativa", d$nombre_parada, ignore.case = TRUE),
                       "alternativa", "principal")
  clave_ro <- paste(d$recorrido, d$orden)
  con_alt <- clave_ro %in% clave_ro[d$variante == "alternativa"]
  d$dias <- ifelse(d$variante == "alternativa", "Sáb-Dom", ifelse(con_alt, "Lun-Vie", "Todos"))
  if (any(d$variante == "alternativa")) {
    anotar("Paradas con el mismo orden diferenciadas como variante principal/alternativa: %d",
           sum(con_alt))
  }
  d$nombre <- sprintf("%02d. %s", d$orden, d$nombre_parada)

  # 7. Barrio al nombre oficial (con tildes) y comuna coherente con el barrio.
  idx <- match(clave_texto(d$barrio), clave_texto(BARRIOS_CABA$barrio))
  renombrar <- !is.na(idx) & d$barrio != BARRIOS_CABA$barrio[idx]
  if (any(renombrar)) {
    pares <- unique(paste0("'", d$barrio[renombrar], "' -> '", BARRIOS_CABA$barrio[idx][renombrar], "'"))
    anotar("Barrios normalizados al catálogo oficial (%d registros): %s",
           sum(renombrar), paste(pares, collapse = "; "))
  }
  d$barrio[!is.na(idx)] <- BARRIOS_CABA$barrio[idx[!is.na(idx)]]
  d$comuna_num <- numero_comuna(d$comuna)
  com_oficial <- BARRIOS_CABA$comuna[idx]
  corr_com <- !is.na(com_oficial) & (is.na(d$comuna_num) | d$comuna_num != com_oficial)
  if (any(corr_com)) anotar("Comuna corregida según el barrio: %d registro(s)", sum(corr_com))
  d$comuna_num[corr_com] <- com_oficial[corr_com]
  d$comuna <- paste("Comuna", d$comuna_num)

  # 8. Atractivos faltantes: se imputan con los puntos de interés que nombra la parada
  #    (p. ej. "Plaza Italia - Ecoparque") y se marcan como imputados.
  d$atractivos_imputado <- is.na(d$atractivos)
  if (any(d$atractivos_imputado)) {
    nombres_base <- trimws(sub("\\(.*\\)", "", d$nombre_parada[d$atractivos_imputado]))
    d$atractivos[d$atractivos_imputado] <- nombres_base
    anotar("Atractivos imputados desde el nombre de la parada (ids %s)",
           paste(d$id[d$atractivos_imputado], collapse = ", "))
  }

  # 9. Atributos derivados y de temporalidad.
  d$distancia_ruta_m <- round(distancia_a_ruta(d$lon, d$lat, d$recorrido, recorridos), 1)
  d$n_atractivos <- lengths(strsplit(d$atractivos, " - ", fixed = TRUE))
  d$fecha_fuente <- fecha_archivo
  d$fecha_etl <- Sys.time()
  d$street_view <- sprintf(
    "https://www.google.com/maps/@?api=1&map_action=pano&viewpoint=%.6f,%.6f", d$lat, d$lon
  )

  d <- d[order(d$recorrido, d$orden, d$variante != "principal"), c(
    "id", "recorrido", "orden", "nombre", "nombre_parada", "variante", "dias",
    "atractivos", "n_atractivos", "atractivos_imputado", "direccion", "barrio", "comuna",
    "comuna_num", "lon", "lat", "distancia_ruta_m", "street_view", "fecha_fuente", "fecha_etl"
  )]
  rownames(d) <- NULL
  list(paradas = d, log = log)
}

cargar <- function(resultado, dir = DIR_PROCESADO) {
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  saveRDS(resultado, file.path(dir, "bus_turistico.rds"))
  p <- resultado$paradas
  p$fecha_etl <- format(p$fecha_etl, "%Y-%m-%d %H:%M:%S")
  utils::write.csv(p, file.path(dir, "paradas_limpias.csv"), row.names = FALSE, fileEncoding = "UTF-8")
  sf::st_write(resultado$recorridos, file.path(dir, "recorridos.geojson"),
               delete_dsn = TRUE, quiet = TRUE)
  cal <- merge(resultado$calidad_antes$resumen, resultado$calidad_despues$resumen,
               by = "dimension", suffixes = c("_antes", "_despues"))
  cal <- cal[match(DIMENSIONES, cal$dimension), ]
  utils::write.csv(cal, file.path(dir, "calidad_resumen.csv"), row.names = FALSE, fileEncoding = "UTF-8")
  utils::write.csv(resultado$reglas, file.path(dir, "calidad_reglas.csv"), row.names = FALSE,
                   fileEncoding = "UTF-8")
  writeLines(resultado$log, file.path(dir, "etl_log.txt"), useBytes = TRUE)
  radar_png(resultado$calidad_antes$resumen, resultado$calidad_despues$resumen,
            file.path(dir, "calidad_radar.png"))
  invisible(resultado)
}

ejecutar_etl <- function() {
  e <- extraer()
  recorridos <- transformar_recorridos(e$recorridos)

  calidad_antes <- evaluar_calidad(preparar_crudo(e$paradas), recorridos, e$fecha_archivo)
  t <- transformar_paradas(e$paradas, recorridos, e$fecha_archivo)
  calidad_despues <- evaluar_calidad(t$paradas, recorridos, e$fecha_archivo)

  recorridos$n_paradas <- as.integer(table(factor(t$paradas$recorrido, levels = recorridos$nombre)))

  resultado <- list(
    paradas = t$paradas,
    recorridos = recorridos,
    calidad_antes = calidad_antes,
    calidad_despues = calidad_despues,
    reglas = comparar_reglas(calidad_antes, calidad_despues),
    log = c(sprintf("ETL ejecutado: %s", format(Sys.time(), "%Y-%m-%d %H:%M:%S")),
            sprintf("Registros leídos: %d | registros cargados: %d",
                    nrow(e$paradas), nrow(t$paradas)),
            t$log),
    fecha_etl = Sys.time()
  )
  cargar(resultado)
}

# Usa la salida del ETL si existe y es más reciente que las fuentes; si no, lo ejecuta.
obtener_datos <- function() {
  fuentes <- c(RUTA_PARADAS_CSV, RUTA_RECORRIDOS_SHP)
  if (file.exists(RUTA_RDS) && file.mtime(RUTA_RDS) >= max(file.mtime(fuentes))) {
    return(readRDS(RUTA_RDS))
  }
  ejecutar_etl()
}
