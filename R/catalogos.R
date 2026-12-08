# Catálogos de referencia y constantes usadas por el ETL, la evaluación de
# calidad y la app. Shiny carga automáticamente todos los archivos de R/.

RUTA_PARADAS_CSV   <- "bus_turistico_paradas.csv"
RUTA_RECORRIDOS_SHP <- "bus_turistico_recorridos/bus_turistico_recorridos.shp"
DIR_PROCESADO      <- "data/procesado"
RUTA_RDS           <- file.path(DIR_PROCESADO, "bus_turistico.rds")

# Límite aproximado de la Ciudad Autónoma de Buenos Aires (WGS84) con margen.
CABA_BBOX <- c(xmin = -58.54, ymin = -34.71, xmax = -58.33, ymax = -34.52)

# Umbrales de las reglas de calidad.
UMBRAL_VERACIDAD_RUTA_M <- 100   # una parada a más de 100 m de su ruta no es creíble
UMBRAL_PRECISION_RUTA_M <- 30    # vereda vs. eje de calle: hasta 30 m es preciso
UMBRAL_DUPLICADO_M      <- 5     # dos paradas del mismo recorrido a < 5 m son duplicado
UMBRAL_ANTIGUEDAD_DIAS  <- 365   # la fuente debe tener menos de un año
MIN_DECIMALES_COORD     <- 6     # 6 decimales ≈ 0,11 m

COLORES_RECORRIDO <- c("Recorrido Rojo" = "#D7263D", "Recorrido Amarillo" = "#E8A800")

# Errores ortográficos conocidos en los nombres de las paradas (valor = corrección).
CORRECCIONES_NOMBRE <- c("El Atenero" = "El Ateneo")

# Los 48 barrios oficiales de la CABA y su comuna (Ley 1777).
BARRIOS_CABA <- data.frame(
  barrio = c(
    "Constitución", "Monserrat", "Puerto Madero", "Retiro", "San Nicolás", "San Telmo",
    "Recoleta",
    "Balvanera", "San Cristóbal",
    "Barracas", "La Boca", "Nueva Pompeya", "Parque Patricios",
    "Almagro", "Boedo",
    "Caballito",
    "Flores", "Parque Chacabuco",
    "Villa Lugano", "Villa Riachuelo", "Villa Soldati",
    "Liniers", "Mataderos", "Parque Avellaneda",
    "Floresta", "Monte Castro", "Vélez Sársfield", "Versalles", "Villa Luro", "Villa Real",
    "Villa del Parque", "Villa Devoto", "Villa General Mitre", "Villa Santa Rita",
    "Coghlan", "Saavedra", "Villa Pueyrredón", "Villa Urquiza",
    "Belgrano", "Colegiales", "Núñez",
    "Palermo",
    "Agronomía", "Chacarita", "La Paternal", "Parque Chas", "Villa Crespo", "Villa Ortúzar"
  ),
  comuna = c(rep(1, 6), 2, rep(3, 2), rep(4, 4), rep(5, 2), 6, rep(7, 2), rep(8, 3),
             rep(9, 3), rep(10, 6), rep(11, 4), rep(12, 4), rep(13, 3), 14, rep(15, 6)),
  stringsAsFactors = FALSE
)

# Clave de comparación sin tildes ni mayúsculas.
clave_texto <- function(x) {
  tolower(chartr("áéíóúÁÉÍÓÚüÜñÑ", "aeiouAEIOUuUnN", trimws(x)))
}
