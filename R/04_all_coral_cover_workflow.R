# Purpose: calculate whole-plot coral cover from TagLab annotation exports.
# Inputs: survey lists in config/all_coral_survey_files/ and the workbooks they name.
# Outputs: cleaned observations, QA tables, cover summaries, and two figures.
# Assumptions: config dates and plot dimensions define each survey. Non-empty
# species labels are coral; missing species and areas are excluded from cover.
# Cover uses the full configured plot area even when sections are missing.
# Check the QA tables before interpreting those surveys as whole-plot estimates.

# Settings ----
# Show the eight species classes with the largest summed area across all surveys.
n_top_species <- 8
# Survey colors: navy for the first date, teal for the second.
survey_colors <- c("#24465C", "#218C83", "#C18C3C", "#80649A", "#B65E50", "#537FAD")

# Packages provide data cleaning, Excel reading, and consistent column names.
library(tidyverse)
library(readxl)
library(janitor)

# File paths ----
# This small setup function finds the project when run with source() or Rscript,
# from selected lines in RStudio, or from the parent CWORI_RStudio folder.
# Paths stay anchored to the project without changing your working directory.
all_coral_find_project_root <- function() {
  source_path <- tryCatch(
    normalizePath(sys.frame(1)$ofile, mustWork = TRUE),
    error = function(e) NA_character_
  )
  rscript_arg <- commandArgs(trailingOnly = FALSE) |>
    str_subset("^--file=") |>
    str_remove("^--file=") |>
    first(default = NA_character_)
  rscript_path <- tryCatch(
    normalizePath(rscript_arg, mustWork = TRUE),
    error = function(e) NA_character_
  )

  # Selected lines have no source() filename, so also check RStudio's editor.
  rstudio_path <- NA_character_
  if (requireNamespace("rstudioapi", quietly = TRUE) && rstudioapi::isAvailable()) {
    rstudio_path <- tryCatch(
      normalizePath(rstudioapi::getActiveDocumentContext()$path, mustWork = TRUE),
      error = function(e) NA_character_
    )
  }

  candidate_dirs <- c(
    dirname(source_path), dirname(rscript_path), dirname(rstudio_path), getwd()
  ) |>
    discard(is.na) |>
    unique()

  for (candidate_dir in candidate_dirs) {
    current_dir <- candidate_dir
    repeat {
      if (dir.exists(file.path(current_dir, "config", "all_coral_survey_files"))) {
        return(current_dir)
      }
      # The RStudio project can open one level above the analysis folder.
      nested_project <- file.path(current_dir, "Coral_survivorship_project")
      if (dir.exists(file.path(nested_project, "config", "all_coral_survey_files"))) {
        return(normalizePath(nested_project, mustWork = TRUE))
      }
      parent_dir <- dirname(current_dir)
      if (identical(parent_dir, current_dir)) break
      current_dir <- parent_dir
    }
  }

  stop(
    "Could not find config/all_coral_survey_files/. Open the ",
    "script in RStudio, or set the working directory to Coral_survivorship_project.",
    call. = FALSE
  )
}

all_coral_project_root <- all_coral_find_project_root()

all_coral_config_path <- file.path(all_coral_project_root, "config", "all_coral_survey_files")
all_coral_raw_dir <- file.path(all_coral_project_root, "data_raw", "All_Coral")
all_coral_processed_dir <- file.path(all_coral_project_root, "data_processed", "all_corals")
all_coral_table_dir <- file.path(all_coral_project_root, "outputs", "Tables", "all_corals")
all_coral_figure_dir <- file.path(all_coral_project_root, "outputs", "Figures", "all_corals")

# 1. Read the survey lists ----
# Each config row identifies one source file, its date, area units, and plot size.
config_files <- sort(list.files(
  all_coral_config_path,
  pattern = "^Plot_[A-H]\\.csv$",
  full.names = TRUE
))
if (length(config_files) == 0) stop("No all-coral survey config files found.")

# Read text first so each column is converted deliberately below.
config_tables <- list()
for (config_file in config_files) {
  config_tables[[basename(config_file)]] <- read_csv(
    config_file,
    show_col_types = FALSE,
    col_types = cols(.default = col_character())
  ) |>
    clean_names() |>
    mutate(config_file = basename(config_file))
}
raw_config <- bind_rows(config_tables)

required_columns <- c(
  "plot", "plot_folder", "year", "file", "sheet", "survey_date",
  "plot_length_m", "plot_width_m", "plot_area_m2", "taglab_area_units", "expected_sections"
)
missing_columns <- setdiff(required_columns, names(raw_config))
if (length(missing_columns) > 0) {
  stop("Config columns missing: ", paste(missing_columns, collapse = ", "))
}

# Blank file entries are unused config rows, not surveys with zero coral.
all_coral_config <- raw_config |>
  filter(!is.na(file), str_squish(file) != "") |>
  mutate(
    plot = str_to_title(str_replace_all(str_squish(plot), "_", " ")),
    year = parse_integer(year),
    survey_date = as.Date(survey_date),
    plot_length_m = parse_double(plot_length_m),
    plot_width_m = parse_double(plot_width_m),
    plot_area_m2 = parse_double(plot_area_m2),
    taglab_area_units = str_to_lower(str_squish(taglab_area_units)),
    path = file.path(all_coral_raw_dir, plot_folder, year, file)
  ) |>
  arrange(plot, survey_date)

if (nrow(all_coral_config) == 0) {
  stop("No active surveys. Confirm area units and surveyed area, then populate a plot config.")
}

# Use the confirmed area directly: a mapped plot need not be rectangular.
# Length and width can remain missing when only total area is known.
# Units and plot area must be known before calculating a percentage.
if (any(!all_coral_config$taglab_area_units %in% c("cm2", "mm2", "m2"))) {
  stop("Confirm area units in the config: use cm2, mm2, or m2.")
}
if (any(is.na(all_coral_config$plot_area_m2) | all_coral_config$plot_area_m2 <= 0)) {
  stop("Every source file needs a positive, confirmed plot area.")
}
if (any(duplicated(all_coral_config$path))) {
  stop("A source file is configured more than once; review the survey lists.")
}
# All section files for a survey must agree on the denominator and coverage.
config_checks <- all_coral_config |>
  group_by(plot, survey_date) |>
  summarise(
    n_areas = n_distinct(plot_area_m2),
    n_section_lists = n_distinct(expected_sections),
    .groups = "drop"
  )
if (any(config_checks$n_areas != 1 | config_checks$n_section_lists != 1)) {
  stop("Section configs disagree on plot area or expected sections.")
}

# 2. Check the source-file paths ----
all_coral_file_audit <- all_coral_config |>
  transmute(
    plot, survey_date, file, sheet, path,
    file_exists = file.exists(path),
    file_size_kb = if_else(file_exists, round(file.size(path) / 1024, 1), NA_real_)
  )
if (any(!all_coral_file_audit$file_exists)) {
  print(filter(all_coral_file_audit, !file_exists))
  stop("Configured source files are missing; see the paths printed above.")
}

# 3. Read and clean each survey ----
# Each CSV can describe one section; an Excel sheet can contain several sections.
# Configure either the section CSVs or their combined workbook, never both.
# A list holds each cleaned file; bind_rows combines them after the loop.
survey_tables <- list()
for (survey_number in seq_len(nrow(all_coral_config))) {
  config_row <- all_coral_config[survey_number, ]
  if (str_to_lower(tools::file_ext(config_row$path)) == "csv") {
    # Read text first to preserve IDs and parse dates and areas explicitly below.
    raw_survey <- read_csv(
      config_row$path,
      col_types = cols(.default = col_character()),
      show_col_types = FALSE
    )
  } else {
    raw_survey <- read_excel(config_row$path, sheet = config_row$sheet)
  }
  raw_survey <- clean_names(raw_survey)

  required_columns <- c(
    "image_name", "tag_lab_date", "tag_lab_type", "tag_lab_genet_id",
    "tag_lab_id", "tag_lab_class_name", "tag_lab_area"
  )
  missing_columns <- setdiff(required_columns, names(raw_survey))
  if (length(missing_columns) > 0) {
    stop(config_row$file, " is missing: ", paste(missing_columns, collapse = ", "))
  }

  # Keep the original labels and areas alongside their cleaned versions.
  # The section is the final number pair (such as 0-1) before .tif in the name.
  # Convert cm² and mm² to m² so coral area and plot area use the same units.
  survey_tables[[survey_number]] <- raw_survey |>
    transmute(
      plot = config_row$plot,
      survey_date = config_row$survey_date,
      source_file = config_row$file,
      image_name = as.character(image_name),
      plot_section = str_extract(basename(image_name), "[0-9]+-[0-9]+(?=\\.tif$)"),
      taglab_date = as.Date(tag_lab_date),
      taglab_type = as.character(tag_lab_type),
      genet_id = as.character(tag_lab_genet_id),
      annotation_id = as.character(tag_lab_id),
      species_raw = as.character(tag_lab_class_name),
      species = na_if(str_to_sentence(str_replace_all(
        str_squish(species_raw), "_", " "
      )), ""),
      area_raw = parse_double(as.character(tag_lab_area)),
      taglab_area_units = config_row$taglab_area_units,
      area_m2 = case_when(
        taglab_area_units == "cm2" ~ area_raw / 10000,
        taglab_area_units == "mm2" ~ area_raw / 1000000,
        taglab_area_units == "m2" ~ area_raw,
        TRUE ~ NA_real_
      ),
      plot_length_m = config_row$plot_length_m,
      plot_width_m = config_row$plot_width_m,
      plot_area_m2 = config_row$plot_area_m2,
      expected_sections = config_row$expected_sections,
      is_coral = !is.na(species) & str_to_lower(species) != "empty"
    )
}
all_coral_observations <- bind_rows(survey_tables)

# 4. Check survey quality ----
# This helper turns distinct values into a readable, semicolon-separated list.
all_coral_collapse <- function(x) {
  x <- sort(unique(na.omit(as.character(x))))
  if (length(x) == 0) "" else paste(x, collapse = "; ")
}

# Check sections across all files for each survey, not each CSV separately.
# Checks flag issues; they do not correct dates, remove duplicates, or fill gaps.
all_coral_survey_qa <- all_coral_observations |>
  group_by(plot, survey_date) |>
  summarise(
    source_file = all_coral_collapse(source_file),
    n_annotation_rows = n(),
    n_images = n_distinct(image_name),
    observed_sections = all_coral_collapse(plot_section),
    expected_sections = first(expected_sections),
    missing_sections = {
      expected <- str_split(first(expected_sections), ";", simplify = TRUE) |>
        as.character() |> str_squish()
      all_coral_collapse(setdiff(expected, unique(plot_section)))
    },
    taglab_dates = all_coral_collapse(taglab_date),
    n_date_mismatches = sum(!is.na(taglab_date) & taglab_date != survey_date),
    n_missing_species = sum(is.na(species)),
    n_missing_area = sum(is.na(area_raw)),
    n_nonpositive_area = sum(!is.na(area_raw) & area_raw <= 0),
    n_duplicate_annotation_ids = sum(duplicated(paste(image_name, annotation_id))),
    .groups = "drop"
  )

# Section totals ignore missing areas (na.rm = TRUE); see survey NA counts above.
# A shared Genet ID is flagged because it may not identify individual colonies.
all_coral_section_qa <- all_coral_observations |>
  group_by(plot, survey_date, source_file, plot_section) |>
  summarise(
    n_annotation_rows = n(),
    n_unique_annotation_ids = n_distinct(annotation_id),
    n_unique_genet_ids = n_distinct(genet_id),
    total_annotated_area_m2 = sum(area_m2[is_coral], na.rm = TRUE),
    .groups = "drop"
  ) |>
  mutate(
    genet_id_warning = n_annotation_rows > 1 & n_unique_genet_ids <= 1
  )

# 5. Calculate total and species cover ----
# Exclude Empty labels, missing species, and missing converted areas.
# Nonpositive areas and duplicate IDs are flagged above but retained here.
# Total cover (%) = summed coral area (m²) / configured plot area (m²) * 100.
# Annotation counts are counts of mapped shapes, not necessarily colonies.
measured_coral <- all_coral_observations |>
  filter(is_coral, !is.na(area_m2))

all_coral_cover_summary <- measured_coral |>
  group_by(plot, survey_date) |>
  summarise(
    plot_area_m2 = first(plot_area_m2),
    taglab_area_units = first(taglab_area_units),
    n_annotations = n(),
    n_species_classes = n_distinct(species),
    total_coral_area_m2 = sum(area_m2),
    percent_coral_cover = 100 * total_coral_area_m2 / first(plot_area_m2),
    .groups = "drop"
  )

# Species cover uses two denominators: the whole plot and all measured coral.
all_coral_species_cover_summary <- measured_coral |>
  group_by(plot, survey_date, species, plot_area_m2) |>
  summarise(
    n_annotations = n(),
    species_area_m2 = sum(area_m2),
    .groups = "drop"
  ) |>
  group_by(plot, survey_date) |>
  mutate(
    percent_plot_cover = 100 * species_area_m2 / plot_area_m2,
    percent_of_coral_cover = 100 * species_area_m2 / sum(species_area_m2)
  ) |>
  ungroup()

# 6. Plot coral cover ----
# Use Coki names for display while retaining Plot names in exported tables.
# Lines connect survey measurements; they are not measurements between surveys.
all_coral_theme <- theme_minimal(base_size = 11) +
  theme(
    plot.title = element_text(face = "bold", size = 14),
    plot.subtitle = element_text(color = "grey35"),
    axis.title = element_text(face = "bold"),
    axis.text = element_text(color = "grey15"),
    panel.grid.minor = element_blank(),
    panel.grid.major.x = element_blank(),
    legend.position = "right"
  )
all_coral_cover_plot <- ggplot(
  all_coral_cover_summary |> mutate(plot = str_replace(plot, "^Plot ", "Coki ")),
  aes(x = survey_date, y = percent_coral_cover, color = plot, group = plot)
) +
  geom_line(linewidth = 0.9) +
  geom_point(size = 2.6) +
  geom_text(
    aes(label = sprintf("%.2f%%", percent_coral_cover)),
    vjust = -0.8,
    size = 3,
    show.legend = FALSE
  ) +
  scale_x_date(
    breaks = sort(unique(all_coral_cover_summary$survey_date)),
    date_labels = "%d %b\n%Y"
  ) +
  scale_y_continuous(labels = scales::label_number(accuracy = 0.1), expand = expansion(mult = c(0.05, 0.16))) +
  labs(
    title = "Whole-Coki coral cover through time",
    subtitle = "All TagLab coral annotations; Empty labels excluded",
    x = "Survey date",
    y = "Coral cover (%)",
    color = "Coki"
  ) +
  all_coral_theme
all_coral_cover_plot
# Rank species by summed area across every survey (including repeated dates).
# Group the remaining classes as Other for the figure only.
all_coral_top_species <- all_coral_species_cover_summary |>
  group_by(species) |>
  summarise(total_area_m2 = sum(species_area_m2), .groups = "drop") |>
  slice_max(total_area_m2, n = n_top_species, with_ties = FALSE) |>
  pull(species)

all_coral_species_plot_data <- all_coral_species_cover_summary |>
  mutate(
    plot = str_replace(plot, "^Plot ", "Coki "),
    species_group = if_else(species %in% all_coral_top_species, species, "Other coral classes")
  ) |>
  group_by(plot, survey_date, species_group) |>
  summarise(percent_plot_cover = sum(percent_plot_cover), .groups = "drop")

# Rank the displayed classes by total cover, with the largest at the top.
# Each bar is an actual survey measurement; no values are filled between dates.
species_order <- all_coral_species_plot_data |>
  group_by(species_group) |>
  summarise(total_cover = sum(percent_plot_cover), .groups = "drop") |>
  arrange(total_cover) |>
  pull(species_group)
survey_dates <- sort(unique(all_coral_species_plot_data$survey_date))
survey_labels <- format(survey_dates, "%d %b %Y")
# Extend the palette if later data contain more than six survey dates.
if (length(survey_dates) > length(survey_colors)) {
  survey_colors <- grDevices::hcl.colors(length(survey_dates), palette = "Dark 3")
}

all_coral_species_plot_data <- all_coral_species_plot_data |>
  mutate(
    species_group = factor(species_group, levels = species_order),
    survey = factor(format(survey_date, "%d %b %Y"), levels = survey_labels)
  )

all_coral_species_cover_plot <- ggplot(
  all_coral_species_plot_data,
  aes(x = percent_plot_cover, y = species_group, fill = survey)) + geom_col(
  position = position_dodge(width = 0.78),
    width = 0.65,
    orientation = "y") +
  facet_wrap(~ plot) +
  scale_y_discrete(labels = function(labels) {
    as.expression(lapply(labels, function(label) {
      if (label == "Other coral classes") label else bquote(italic(.(label)))
    }))
  }) +
  scale_fill_manual(values = setNames(survey_colors[seq_along(survey_labels)], survey_labels)) +
  scale_x_continuous(
    labels = scales::label_number(accuracy = 0.01, suffix = "%"),
    expand = expansion(mult = c(0, 0.05))) +
  labs(
    title = "Coral cover by species",
    subtitle = paste(n_top_species, "largest coral classes; remaining classes combined"),
    x = "Percent of plot area",
    y = NULL,
    fill = NULL) +
  all_coral_theme +
  theme(
    legend.position = "top",
    legend.justification = "left",
    panel.grid.major.x = element_line(color = "grey90"),
    panel.grid.major.y = element_blank(),
    axis.text.y = element_text(size = 10),
    strip.text = element_text(face = "bold", size = 12)
  )
all_coral_species_cover_plot
# 7. Save outputs ----
# These files are regenerated on each run; raw source files stay unchanged.
dir.create(all_coral_processed_dir, recursive = TRUE, showWarnings = FALSE)
dir.create(all_coral_table_dir, recursive = TRUE, showWarnings = FALSE)
dir.create(all_coral_figure_dir, recursive = TRUE, showWarnings = FALSE)
write_csv(
  all_coral_observations,
  file.path(all_coral_processed_dir, "all_coral_observations.csv.gz")
)

write_csv(all_coral_file_audit, file.path(all_coral_table_dir, "all_coral_file_audit.csv"))
write_csv(all_coral_survey_qa, file.path(all_coral_table_dir, "all_coral_survey_qa.csv"))
write_csv(all_coral_section_qa, file.path(all_coral_table_dir, "all_coral_section_qa.csv"))
write_csv(all_coral_cover_summary, file.path(all_coral_table_dir, "all_coral_cover_summary.csv"))
write_csv(all_coral_species_cover_summary, file.path(all_coral_table_dir, "all_coral_species_cover_summary.csv"))

ggsave(
  file.path(all_coral_figure_dir, "all_coral_cover_over_time_plot.png"),
  all_coral_cover_plot,
  width = 8,
  height = 5,
  dpi = 300
)
ggsave(
  file.path(all_coral_figure_dir, "all_coral_species_cover_over_time_plot.png"),
  all_coral_species_cover_plot,
  width = 9,
  height = 6.5,
  dpi = 300
)

message("Built all-coral cover workflow outputs.")
