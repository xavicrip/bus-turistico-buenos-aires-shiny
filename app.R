# Bus Turístico de Buenos Aires: app cliente-servidor en Shiny.
# Ejecutar:  Rscript -e 'shiny::runApp(".", launch.browser = TRUE)'
# Los archivos de R/ (catálogos, calidad, ETL) se cargan automáticamente.

suppressPackageStartupMessages({
  library(shiny)
  library(bslib)
  library(leaflet)
  library(sf)
  library(plotly)
  library(DT)
})

datos_iniciales <- obtener_datos()
RECORRIDOS <- datos_iniciales$recorridos$nombre

esc <- htmltools::htmlEscape

popup_parada <- function(p) {
  sprintf(
    paste0(
      "<div style='min-width:230px'><b>%s</b><br><span style='color:%s'>&#9632;</span> %s",
      " &middot; %s<br><small>%s<br>%s, %s</small><hr style='margin:6px 0'>",
      "<small><b>Atractivos:</b> %s</small><br>",
      "<a href='%s' target='_blank'>Ver en Google Street View &#8599;</a></div>"
    ),
    esc(p$nombre), COLORES_RECORRIDO[p$recorrido], esc(p$recorrido), esc(p$dias),
    esc(p$direccion), esc(p$barrio), esc(p$comuna),
    esc(gsub(" - ", " · ", p$atractivos)), p$street_view
  )
}

ui <- page_navbar(
  title = "Bus Turístico de Buenos Aires",
  theme = bs_theme(version = 5, primary = "#D7263D"),
  fillable = "Mapa",

  nav_panel(
    "Mapa",
    layout_sidebar(
      sidebar = sidebar(
        width = 340,
        checkboxGroupInput("recorridos", "Recorridos visibles", RECORRIDOS, selected = RECORRIDOS),
        tags$hr(),
        tags$h6("Simular el viaje"),
        selectInput("tour_recorrido", "Recorrido del bus", RECORRIDOS),
        radioButtons("tour_dia", "Día", c("Lun-Vie", "Sáb-Dom"), inline = TRUE),
        sliderInput("tour_vel", "Segundos por parada", min = 1, max = 10, value = 3),
        div(
          class = "d-flex gap-2",
          actionButton("tour_prev", NULL, icon = icon("backward-step"), title = "Parada anterior"),
          actionButton("tour_play", "Iniciar", icon = icon("play"), class = "btn-primary flex-fill"),
          actionButton("tour_next", NULL, icon = icon("forward-step"), title = "Parada siguiente")
        ),
        checkboxInput("tour_seguir", "Centrar el mapa en el bus", TRUE),
        uiOutput("tour_tarjeta")
      ),
      layout_columns(
        fill = FALSE,
        value_box("Paradas", textOutput("vb_paradas"), showcase = icon("location-dot")),
        value_box("Kilómetros de recorrido", textOutput("vb_km"), showcase = icon("route")),
        value_box("Atractivos turísticos", textOutput("vb_atractivos"), showcase = icon("landmark"))
      ),
      card(full_screen = TRUE, leafletOutput("mapa", height = "100%"))
    )
  ),

  nav_panel(
    "Paradas",
    card(card_header("Paradas después del ETL"), DTOutput("tabla_paradas"))
  ),

  nav_panel(
    "Calidad de datos",
    layout_columns(
      col_widths = c(7, 5),
      card(
        card_header("Reporte de calidad: antes vs. después del ETL"),
        plotlyOutput("radar", height = "460px")
      ),
      card(
        card_header("Puntaje por dimensión (%)"),
        tableOutput("tabla_dim"),
        tags$p(class = "small text-muted",
               "Puntaje = % de verificaciones (registro × regla) que cumplen. ",
               "El detalle de reglas está abajo."),
        div(
          class = "d-flex gap-2 flex-wrap",
          actionButton("reejecutar", "Re-ejecutar ETL", icon = icon("rotate")),
          downloadButton("dl_reglas", "Reglas (CSV)"),
          downloadButton("dl_radar", "Araña (PNG)")
        )
      )
    ),
    card(card_header("Reglas evaluadas"), DTOutput("tabla_reglas")),
    card(card_header("Bitácora del ETL"), verbatimTextOutput("log"))
  )
)

server <- function(input, output, session) {
  datos <- reactiveVal(datos_iniciales)

  paradas_vis <- reactive({
    p <- datos()$paradas
    p[p$recorrido %in% input$recorridos, ]
  })
  rutas_vis <- reactive({
    r <- datos()$recorridos
    r[r$nombre %in% input$recorridos, ]
  })

  # ---- Indicadores ---------------------------------------------------------
  output$vb_paradas <- renderText(nrow(paradas_vis()))
  output$vb_km <- renderText(format(sum(rutas_vis()$longitud_km), decimal.mark = ","))
  output$vb_atractivos <- renderText({
    a <- unlist(strsplit(paradas_vis()$atractivos, " - ", fixed = TRUE))
    length(unique(trimws(a)))
  })

  # ---- Mapa (Leaflet + teselas de OpenStreetMap) ---------------------------
  output$mapa <- renderLeaflet({
    leaflet(options = leafletOptions(zoomControl = TRUE)) |>
      addTiles(group = "Calles (OpenStreetMap)") |>
      addProviderTiles(providers$CartoDB.Positron, group = "Claro (CARTO)") |>
      addLayersControl(baseGroups = c("Calles (OpenStreetMap)", "Claro (CARTO)"),
                       overlayGroups = c("Recorridos", "Paradas"),
                       options = layersControlOptions(collapsed = TRUE)) |>
      addLegend("bottomright", colors = unname(COLORES_RECORRIDO),
                labels = names(COLORES_RECORRIDO), title = "Recorridos", opacity = 1) |>
      fitBounds(-58.452, -34.644, -58.356, -34.540)
  })

  observe({
    p <- paradas_vis()
    r <- rutas_vis()
    proxy <- leafletProxy("mapa") |> clearGroup("Recorridos") |> clearGroup("Paradas")
    if (nrow(r) > 0) {
      proxy |> addPolylines(data = r, color = ~color, weight = 5, opacity = 0.85,
                            label = ~paste0(nombre, " · ", longitud_km, " km"), group = "Recorridos")
    }
    if (nrow(p) > 0) {
      proxy |> addCircleMarkers(
        data = p, lng = ~lon, lat = ~lat, radius = 7, weight = 2, color = "white",
        fillColor = unname(COLORES_RECORRIDO[p$recorrido]), fillOpacity = 1,
        label = ~nombre, popup = popup_parada(p), layerId = ~paste0("p", id), group = "Paradas"
      )
    }
  })

  # ---- Simulación del viaje ------------------------------------------------
  tour <- reactive({
    p <- datos()$paradas
    p <- p[p$recorrido == input$tour_recorrido, ]
    excluir <- if (input$tour_dia == "Lun-Vie") "Sáb-Dom" else "Lun-Vie"
    p <- p[p$dias != excluir, ]
    p[order(p$orden), ]
  })
  estado <- reactiveValues(i = 1L, play = FALSE, pasos = 0L)

  avanzar <- function(k) {
    n <- nrow(tour())
    estado$i <- ((estado$i - 1L + k) %% n) + 1L
    estado$pasos <- estado$pasos + 1L
  }
  observeEvent(list(input$tour_recorrido, input$tour_dia), estado$i <- 1L, ignoreInit = TRUE)
  observeEvent(input$tour_next, avanzar(1L))
  observeEvent(input$tour_prev, avanzar(-1L))
  observeEvent(input$tour_play, {
    estado$play <- !estado$play
    updateActionButton(session, "tour_play",
                       label = if (estado$play) "Pausar" else "Iniciar",
                       icon = icon(if (estado$play) "pause" else "play"))
  })
  observe({
    req(estado$play)
    invalidateLater(input$tour_vel * 1000)
    isolate(avanzar(1L))
  })
  observeEvent(input$mapa_marker_click, {
    j <- match(sub("^p", "", input$mapa_marker_click$id), tour()$id)
    if (!is.na(j)) {
      estado$i <- j
      estado$pasos <- estado$pasos + 1L
    }
  })

  parada_actual <- reactive({
    s <- tour()
    req(nrow(s) > 0)
    s[min(estado$i, nrow(s)), ]
  })

  observe({
    par <- parada_actual()
    color_icono <- if (par$recorrido == "Recorrido Rojo") "red" else "orange"
    proxy <- leafletProxy("mapa") |>
      removeMarker("bus") |>
      addAwesomeMarkers(
        lng = par$lon, lat = par$lat, layerId = "bus",
        icon = awesomeIcons(icon = "bus", library = "fa", markerColor = color_icono, iconColor = "white"),
        label = paste("Bus en", par$nombre),
        options = markerOptions(zIndexOffset = 1000)
      )
    if (isTRUE(input$tour_seguir) && isolate(estado$pasos) > 0) {
      proxy |> flyTo(par$lon, par$lat, zoom = 15, options = list(duration = 0.8))
    }
  })

  output$tour_tarjeta <- renderUI({
    par <- parada_actual()
    s <- tour()
    sig <- s[(min(estado$i, nrow(s)) %% nrow(s)) + 1, ]
    atr <- strsplit(par$atractivos, " - ", fixed = TRUE)[[1]]
    card(
      class = "mt-2",
      card_body(
        padding = 10,
        tags$small(class = "text-muted",
                   sprintf("Parada %d de %d · %s", estado$i, nrow(s), par$recorrido)),
        tags$h6(class = "mt-1 mb-1", par$nombre_parada),
        tags$small(par$direccion, tags$br(), paste0(par$barrio, ", ", par$comuna)),
        tags$ul(class = "small mt-2 mb-2 ps-3", lapply(atr, tags$li)),
        if (isTRUE(par$atractivos_imputado)) {
          tags$small(class = "text-warning", "Atractivos imputados por el ETL desde el nombre.")
        },
        tags$a(href = par$street_view, target = "_blank", class = "btn btn-sm btn-outline-primary mt-1",
               icon("street-view"), "Google Street View"),
        tags$hr(class = "my-2"),
        tags$small(tags$b("Próxima: "), sig$nombre)
      )
    )
  })

  # ---- Tabla de paradas ----------------------------------------------------
  output$tabla_paradas <- renderDT({
    p <- datos()$paradas
    t <- data.frame(
      Recorrido = p$recorrido, Orden = p$orden, Parada = p$nombre_parada, Días = p$dias,
      Dirección = p$direccion, Barrio = p$barrio, Comuna = p$comuna,
      Atractivos = p$atractivos, `Imputado` = ifelse(p$atractivos_imputado, "Sí", "No"),
      `Dist. a ruta (m)` = p$distancia_ruta_m,
      `Street View` = sprintf("<a href='%s' target='_blank'>Ver</a>", p$street_view),
      check.names = FALSE
    )
    datatable(t, escape = -ncol(t), rownames = FALSE, filter = "top",
              options = list(pageLength = 15, scrollX = TRUE))
  })

  # ---- Calidad de datos ----------------------------------------------------
  output$radar <- renderPlotly({
    a <- datos()$calidad_antes$resumen
    d <- datos()$calidad_despues$resumen
    th <- c(a$dimension, a$dimension[1])
    minimo <- max(0, floor(min(a$puntaje, d$puntaje) / 10) * 10 - 10)
    plot_ly(type = "scatterpolar", mode = "lines+markers") |>
      add_trace(r = c(d$puntaje, d$puntaje[1]), theta = th, name = "Después del ETL",
                fill = "toself", fillcolor = "rgba(26,115,232,0.25)",
                line = list(color = "#1A73E8"), marker = list(color = "#1A73E8")) |>
      add_trace(r = c(a$puntaje, a$puntaje[1]), theta = th, name = "Antes del ETL",
                fill = "toself", fillcolor = "rgba(95,99,104,0.25)",
                line = list(color = "#5F6368"), marker = list(color = "#5F6368")) |>
      layout(polar = list(radialaxis = list(visible = TRUE, range = c(minimo, 100), ticksuffix = "%")),
             legend = list(orientation = "h", x = 0.5, xanchor = "center", y = -0.1),
             margin = list(t = 30, b = 30))
  })

  output$tabla_dim <- renderTable({
    a <- datos()$calidad_antes$resumen
    d <- datos()$calidad_despues$resumen
    data.frame(Dimensión = a$dimension, Antes = a$puntaje, Después = d$puntaje,
               Mejora = d$puntaje - a$puntaje, check.names = FALSE)
  }, digits = 1, striped = TRUE, width = "100%")

  output$tabla_reglas <- renderDT({
    r <- datos()$reglas
    names(r) <- c("Dimensión", "Regla", "% antes", "Ids que fallan (antes)",
                  "% después", "Ids que fallan (después)")
    datatable(r, rownames = FALSE, options = list(pageLength = 30, dom = "ft", scrollX = TRUE)) |>
      formatStyle(c("% antes", "% después"),
                  color = styleInterval(c(99.99), c("#B3261E", "#1E7E34")), fontWeight = "bold")
  })

  output$log <- renderText(paste(datos()$log, collapse = "\n"))

  observeEvent(input$reejecutar, {
    id <- showNotification("Ejecutando ETL…", duration = NULL)
    on.exit(removeNotification(id))
    datos(ejecutar_etl())
    showNotification("ETL completado", type = "message")
  })

  output$dl_reglas <- downloadHandler(
    filename = function() "calidad_reglas.csv",
    content = function(file) file.copy(file.path(DIR_PROCESADO, "calidad_reglas.csv"), file)
  )
  output$dl_radar <- downloadHandler(
    filename = function() "calidad_radar.png",
    content = function(file) file.copy(file.path(DIR_PROCESADO, "calidad_radar.png"), file)
  )
}

shinyApp(ui, server)
