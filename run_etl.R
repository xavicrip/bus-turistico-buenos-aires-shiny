# Ejecuta el ETL sin levantar la app:  Rscript run_etl.R
suppressPackageStartupMessages(library(sf))
for (f in list.files("R", pattern = "\\.R$", full.names = TRUE)) source(f, encoding = "UTF-8")

r <- ejecutar_etl()

cat(r$log, sep = "\n")
cat("\nCalidad por dimensión (%):\n")
m <- merge(r$calidad_antes$resumen, r$calidad_despues$resumen, by = "dimension",
           suffixes = c("_antes", "_despues"))
print(m[match(DIMENSIONES, m$dimension), ], row.names = FALSE)
cat("\nSalidas en", DIR_PROCESADO, "\n")
