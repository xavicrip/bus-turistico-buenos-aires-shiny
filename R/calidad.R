# Evaluación de calidad de datos en seis dimensiones.
#
# Cada dimensión se compone de reglas que se evalúan registro por registro.
# Puntaje de la dimensión = % de verificaciones (registro x regla) que cumplen.
# La misma función se aplica a los datos crudos y a los transformados, de modo
# que el "antes" y el "después" del ETL son comparables.

DIMENSIONES <- c("Completitud", "Unicidad", "Temporalidad", "Veracidad", "Precisión", "Consistencia")

parse_wkt_point <- function(x) {
  m <- regmatches(x, regexec(
    "^\\s*POINT\\s*\\(\\s*(-?[0-9.]+)\\s+(-?[0-9.]+)\\s*\\)\\s*$", x
  ))
  data.frame(
    lon = vapply(m, function(v) if (length(v) == 3) as.numeric(v[2]) else NA_real_, numeric(1)),
    lat = vapply(m, function(v) if (length(v) == 3) as.numeric(v[3]) else NA_real_, numeric(1))
  )
}

decimales <- function(x) {
  s <- sub("0+$", "", sprintf("%.10f", abs(x)))
  ifelse(is.na(x), 0L, nchar(sub("^[0-9]*\\.?", "", s)))
}

vacio <- function(x) is.na(x) | trimws(as.character(x)) == ""

texto_limpio <- function(x) {
  vacio(x) | as.character(x) == gsub("\\s+", " ", trimws(as.character(x)))
}

numero_comuna <- function(x) suppressWarnings(as.integer(sub("^\\s*Comuna\\s+", "", x)))

# Distancia (m) de cada parada a la geometría de su recorrido; NA si no se puede medir.
distancia_a_ruta <- function(lon, lat, recorrido, rutas) {
  out <- rep(NA_real_, length(lon))
  ok <- !is.na(lon) & !is.na(lat) & recorrido %in% rutas$nombre
  if (!any(ok)) return(out)
  pts <- sf::st_as_sf(data.frame(lon = lon[ok], lat = lat[ok]),
                      coords = c("lon", "lat"), crs = 4326)
  m <- sf::st_distance(pts, rutas)
  out[ok] <- as.numeric(m[cbind(seq_len(nrow(pts)), match(recorrido[ok], rutas$nombre))])
  out
}

# Distancia (m) a la parada más cercana del mismo recorrido.
distancia_vecina_mismo_recorrido <- function(lon, lat, recorrido) {
  out <- rep(Inf, length(lon))
  ok <- which(!is.na(lon) & !is.na(lat))
  if (length(ok) < 2) return(out)
  pts <- sf::st_as_sf(data.frame(lon = lon[ok], lat = lat[ok]),
                      coords = c("lon", "lat"), crs = 4326)
  m <- matrix(as.numeric(sf::st_distance(pts)), length(ok))
  diag(m) <- Inf
  m[outer(recorrido[ok], recorrido[ok], "!=")] <- Inf
  out[ok] <- apply(m, 1, min)
  out
}

# d: data.frame con columnas id, nombre, recorrido, atractivos, direccion,
#    barrio, comuna, lon, lat, orden y, opcionalmente, variante y fecha_fuente.
# rutas: sf con columna `nombre`.
# fecha_archivo: fecha de modificación de la fuente.
evaluar_calidad <- function(d, rutas, fecha_archivo, fecha_ref = Sys.Date()) {
  n <- nrow(d)
  reglas <- list()
  regla <- function(dimension, nombre, cumple) {
    cumple[is.na(cumple)] <- FALSE
    reglas[[length(reglas) + 1]] <<- data.frame(
      dimension = dimension, regla = nombre, id = d$id, cumple = as.logical(cumple),
      stringsAsFactors = FALSE
    )
  }

  dist_ruta <- distancia_a_ruta(d$lon, d$lat, d$recorrido, rutas)
  num_com   <- numero_comuna(d$comuna)
  variante  <- if ("variante" %in% names(d)) d$variante else rep("", n)

  # --- Completitud: cada campo obligatorio presente -------------------------
  for (campo in c("id", "nombre", "recorrido", "atractivos", "direccion",
                  "barrio", "comuna", "lon", "lat")) {
    regla("Completitud", paste0("Campo '", campo, "' informado"), !vacio(d[[campo]]))
  }

  # --- Unicidad -------------------------------------------------------------
  regla("Unicidad", "Identificador único",
        !(duplicated(d$id) | duplicated(d$id, fromLast = TRUE)))
  clave <- paste(d$recorrido, d$orden, variante)
  regla("Unicidad", "Clave recorrido + orden + variante única",
        !(duplicated(clave) | duplicated(clave, fromLast = TRUE)))
  regla("Unicidad", sprintf("Sin otra parada del recorrido a < %d m", UMBRAL_DUPLICADO_M),
        distancia_vecina_mismo_recorrido(d$lon, d$lat, d$recorrido) >= UMBRAL_DUPLICADO_M)

  # --- Temporalidad ---------------------------------------------------------
  tiene_fecha <- if ("fecha_fuente" %in% names(d)) !is.na(d$fecha_fuente) else rep(FALSE, n)
  regla("Temporalidad", "Registro con fecha de actualización", tiene_fecha)
  edad <- as.numeric(difftime(as.Date(fecha_ref), as.Date(fecha_archivo), units = "days"))
  regla("Temporalidad", sprintf("Fuente con antigüedad <= %d días", UMBRAL_ANTIGUEDAD_DIAS),
        rep(edad <= UMBRAL_ANTIGUEDAD_DIAS, n))

  # --- Veracidad ------------------------------------------------------------
  regla("Veracidad", "Coordenadas dentro de CABA",
        d$lon >= CABA_BBOX["xmin"] & d$lon <= CABA_BBOX["xmax"] &
          d$lat >= CABA_BBOX["ymin"] & d$lat <= CABA_BBOX["ymax"])
  regla("Veracidad", "Barrio en el catálogo oficial", d$barrio %in% BARRIOS_CABA$barrio)
  regla("Veracidad", "Comuna válida (1 a 15)", !is.na(num_com) & num_com >= 1 & num_com <= 15)
  regla("Veracidad", "Recorrido existe en la capa de rutas", d$recorrido %in% rutas$nombre)
  regla("Veracidad", sprintf("Parada a <= %d m de su recorrido", UMBRAL_VERACIDAD_RUTA_M),
        dist_ruta <= UMBRAL_VERACIDAD_RUTA_M)
  sin_prefijo <- sub("^\\d+\\.\\s*", "", d$nombre)
  regla("Veracidad", "Nombre sin errores ortográficos conocidos",
        !(sin_prefijo %in% names(CORRECCIONES_NOMBRE)))

  # --- Precisión ------------------------------------------------------------
  regla("Precisión", sprintf("Coordenadas con >= %d decimales", MIN_DECIMALES_COORD),
        decimales(d$lon) >= MIN_DECIMALES_COORD & decimales(d$lat) >= MIN_DECIMALES_COORD)
  regla("Precisión", sprintf("Parada a <= %d m del eje de su recorrido", UMBRAL_PRECISION_RUTA_M),
        dist_ruta <= UMBRAL_PRECISION_RUTA_M)
  regla("Precisión", "Dirección con altura o intersección",
        grepl("\\d|\\by\\b|esquina", d$direccion))

  # --- Consistencia ---------------------------------------------------------
  regla("Consistencia", "Nombre con formato 'NN. Nombre'", grepl("^\\d{2}\\. \\S", d$nombre))
  regla("Consistencia", "Textos sin espacios sobrantes",
        Reduce(`&`, lapply(c("nombre", "recorrido", "atractivos", "direccion", "barrio", "comuna"),
                           function(f) texto_limpio(d[[f]]))))
  com_oficial <- BARRIOS_CABA$comuna[match(clave_texto(d$barrio), clave_texto(BARRIOS_CABA$barrio))]
  regla("Consistencia", "Barrio coherente con su comuna", !is.na(com_oficial) & com_oficial == num_com)
  secuencia_ok <- tapply(d$orden, d$recorrido, function(o) {
    u <- sort(unique(o[!is.na(o)])); length(u) > 0 && identical(as.integer(u), 0:(length(u) - 1L))
  })
  regla("Consistencia", "Secuencia de orden continua en el recorrido",
        !is.na(d$orden) & secuencia_ok[d$recorrido])
  regla("Consistencia", "Atractivos separados de forma uniforme (' - ')",
        vacio(d$atractivos) | vapply(strsplit(as.character(d$atractivos), " - ", fixed = TRUE),
                                     function(v) all(nzchar(trimws(v))), logical(1)))

  detalle <- do.call(rbind, reglas)
  resumen <- aggregate(cumple ~ dimension, detalle, function(x) round(100 * mean(x), 1))
  names(resumen)[2] <- "puntaje"
  resumen <- resumen[match(DIMENSIONES, resumen$dimension), ]
  rownames(resumen) <- NULL

  list(resumen = resumen, detalle = detalle, distancia_ruta = dist_ruta)
}

# Tabla por regla: % de cumplimiento antes/después e ids que fallan.
comparar_reglas <- function(antes, despues) {
  f <- function(det, sufijo) {
    a <- aggregate(cumple ~ dimension + regla, det, function(x) round(100 * mean(x), 1))
    fallan <- aggregate(id ~ dimension + regla, det[!det$cumple, , drop = FALSE],
                        function(x) paste(sort(unique(x)), collapse = ", "))
    a <- merge(a, fallan, all.x = TRUE)
    a$id[is.na(a$id)] <- ""
    names(a)[3:4] <- paste0(c("pct_", "ids_fallan_"), sufijo)
    a
  }
  m <- merge(f(antes$detalle, "antes"), f(despues$detalle, "despues"), all = TRUE)
  m[order(match(m$dimension, DIMENSIONES), m$regla), ]
}

# Gráfico de araña estático (PNG) con base R: antes vs. después del ETL.
radar_png <- function(antes, despues, archivo) {
  png(archivo, width = 1100, height = 1000, res = 150)
  on.exit(dev.off())
  k <- length(DIMENSIONES)
  ang <- pi / 2 - 2 * pi * (0:(k - 1)) / k
  minimo <- max(0, floor(min(antes$puntaje, despues$puntaje) / 10) * 10 - 10)
  esc <- function(v) (v - minimo) / (100 - minimo)
  par(mar = c(2, 2, 3, 2))
  plot(NA, xlim = c(-1.45, 1.45), ylim = c(-1.3, 1.35), asp = 1, axes = FALSE, ann = FALSE)
  title("Reporte de calidad de datos - Bus Turístico de Buenos Aires", cex.main = 0.95)
  niveles <- seq(minimo, 100, length.out = 5)
  for (lv in niveles) {
    r <- esc(lv)
    polygon(r * cos(ang), r * sin(ang), border = "grey80")
    text(0.02, r, sprintf("%.0f", lv), cex = 0.6, col = "grey45", adj = 0)
  }
  segments(0, 0, cos(ang), sin(ang), col = "grey80")
  text(1.2 * cos(ang), 1.13 * sin(ang), DIMENSIONES, cex = 0.8, font = 2)
  dibujar <- function(v, col) {
    r <- esc(v)
    polygon(r * cos(ang), r * sin(ang), col = adjustcolor(col, 0.25), border = col, lwd = 2)
    points(r * cos(ang), r * sin(ang), pch = 19, col = col)
  }
  dibujar(despues$puntaje, "#1A73E8")
  dibujar(antes$puntaje, "#5F6368")
  legend("bottom", horiz = TRUE, bty = "n", cex = 0.8, fill = adjustcolor(c("#5F6368", "#1A73E8"), 0.5),
         border = c("#5F6368", "#1A73E8"),
         legend = c(sprintf("Antes del ETL (%.1f)", mean(antes$puntaje)),
                    sprintf("Después del ETL (%.1f)", mean(despues$puntaje))))
  invisible(archivo)
}
