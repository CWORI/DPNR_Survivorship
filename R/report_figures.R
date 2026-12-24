# Shared styling and scalable figure cards for both monitoring reports.
# Source after loading ggplot2. The viewer opens the embedded SVG at full size.
# Figure layout ----
reef <- "#006D70"
blue <- "#315A96"
coral <- "#BC5036"
ink <- "#153B46"
chart_style <- theme_minimal(base_size = 14) +
  theme(
    panel.grid.minor = element_blank(),
    panel.grid.major.x = element_blank(),
    panel.grid.major.y = element_line(colour = "#E1EBEB"),
    axis.text = element_text(colour = ink),
    axis.title = element_text(colour = ink, size = 12),
    legend.position = "bottom", legend.title = element_blank(),
    legend.text = element_text(size = 11),
    strip.text = element_text(face = "bold", colour = ink),
    plot.margin = margin(10, 15, 8, 10)
  )

# Embed each vector graphic in its own image so repeated SVG clip IDs stay local.
# The browser can open any figure at full size, including on a phone.
figure_card <- function(title, caption, chart, width = 6, height = 3.6) {
  drawing <- svglite::svgstring(width = width, height = height)
  tryCatch(print(chart + chart_style), finally = dev.off())
  image <- base64enc::dataURI(charToRaw(as.character(drawing())), mime = "image/svg+xml")
  cat(sprintf(
    '<article class="reef-card"><h3>%s</h3><p>%s</p><button type="button" class="reef-zoom" aria-label="Enlarge %s"><img src="%s" alt="%s"></button></article>\n',
    title, caption, title, image, title
  ))
}
