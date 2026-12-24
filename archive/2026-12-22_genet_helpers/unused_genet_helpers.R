# Historical functions from workflow 03. The website uses object lineage in 06.
outplant_binomial_percent_ci <- function(successes, trials) {
  if (is.na(trials) || trials == 0 || is.na(successes)) {
    return(tibble(percent_survival_low = NA_real_, percent_survival_high = NA_real_))
  }

  ci <- binom.test(successes, trials)$conf.int * 100

  tibble(
    percent_survival_low = ci[[1]],
    percent_survival_high = ci[[2]]
  )
}

# Analysis summaries ------------------------------------------------------------
# Cumulative survivorship is baseline-based: the first survey month is 100%, and later months ask how many baseline Genets are still present. Once a baseline Genet is absent, it remains counted as dead for later months.
outplant_summarize_cumulative_survival <- function(monthly_observations, coral_intervals) {
  baseline_month_lookup <- monthly_observations %>%
    filter(present) %>%
    group_by(plot, plot_section, plot_section_label) %>%
    slice_min(month_order, n = 1, with_ties = FALSE) %>%
    ungroup() %>%
    transmute(
      plot,
      plot_section,
      plot_section_label,
      baseline_month_order = month_order,
      baseline_month = month,
      baseline_date = survey_date
    )

  baseline_genets <- monthly_observations %>%
    inner_join(
      baseline_month_lookup,
      by = c("plot", "plot_section", "plot_section_label")
    ) %>%
    filter(month_order == baseline_month_order, present) %>%
    select(
      plot, plot_section, plot_section_label, baseline_month_order,
      baseline_month, baseline_date, genet, species
    )

  month_lookup <- monthly_observations %>%
    distinct(plot, plot_section, plot_section_label, month_order, month, survey_date) %>%
    inner_join(
      baseline_month_lookup %>%
        select(plot, plot_section, plot_section_label, baseline_month_order),
      by = c("plot", "plot_section", "plot_section_label")
    ) %>%
    filter(month_order >= baseline_month_order) %>%
    arrange(plot, plot_section, month_order)

  baseline_by_plot <- baseline_genets %>%
    group_by(plot, plot_section, plot_section_label) %>%
    summarise(
      baseline_month = first(baseline_month),
      baseline_date = first(baseline_date),
      n_baseline = n_distinct(genet),
      .groups = "drop"
    )

  baseline_tracking <- baseline_genets %>%
    select(plot, plot_section, plot_section_label, genet, species) %>%
    inner_join(month_lookup, by = c("plot", "plot_section", "plot_section_label"), relationship = "many-to-many") %>%
    left_join(
      monthly_observations %>% select(plot, plot_section, month_order, month, survey_date, genet, present, area_m2),
      by = c("plot", "plot_section", "month_order", "month", "survey_date", "genet")
    ) %>%
    mutate(
      present = replace_na(present, FALSE),
      area_m2 = replace_na(area_m2, 0)
    ) %>%
    arrange(plot, plot_section, genet, month_order) %>%
    group_by(plot, plot_section, genet) %>%
    mutate(
      surviving_from_baseline = cumall(present),
      died_this_interval = lag(surviving_from_baseline, default = TRUE) & !surviving_from_baseline,
      area_m2 = if_else(surviving_from_baseline, area_m2, 0)
    ) %>%
    ungroup()

  baseline_tracking %>%
    group_by(plot, plot_section, plot_section_label, month_order, month, survey_date) %>%
    summarise(
      n_surviving_from_baseline = sum(surviving_from_baseline, na.rm = TRUE),
      n_died_interval = sum(died_this_interval, na.rm = TRUE),
      baseline_surviving_area_m2 = sum(area_m2, na.rm = TRUE),
      .groups = "drop"
    ) %>%
    group_by(plot, plot_section) %>%
    mutate(cumulative_deaths_observed = cumsum(n_died_interval)) %>%
    ungroup() %>%
    left_join(baseline_by_plot, by = c("plot", "plot_section", "plot_section_label")) %>%
    mutate(
      percent_cumulative_survival = 100 * n_surviving_from_baseline / n_baseline,
      ci = map2(n_surviving_from_baseline, n_baseline, outplant_binomial_percent_ci)
    ) %>%
    unnest_wider(ci) %>%
    rename(
      percent_cumulative_survival_low = percent_survival_low,
      percent_cumulative_survival_high = percent_survival_high
    ) %>%
    arrange(plot, plot_section, month_order)
}

outplant_summarize_cumulative_survival_by_plot <- function(section_cumulative_survival) {
  complete_plot_months <- section_cumulative_survival %>%
    distinct(plot, plot_section, plot_section_label) %>%
    group_by(plot) %>%
    summarise(
      expected_plot_sections = n_distinct(plot_section),
      expected_plot_section_labels = str_c(sort(unique(plot_section_label)), collapse = "; "),
      .groups = "drop"
    )

  section_cumulative_survival %>%
    group_by(plot, month_order, month, survey_date) %>%
    summarise(
      n_plot_sections = n_distinct(plot_section),
      plot_section_labels = str_c(sort(unique(plot_section_label)), collapse = "; "),
      plot_section = "all",
      plot_section_label = first(plot),
      baseline_month = str_c(sort(unique(baseline_month)), collapse = "; "),
      baseline_date = min(baseline_date, na.rm = TRUE),
      n_baseline = sum(n_baseline, na.rm = TRUE),
      n_died_interval = sum(n_died_interval, na.rm = TRUE),
      cumulative_deaths_observed = sum(cumulative_deaths_observed, na.rm = TRUE),
      n_surviving_from_baseline = sum(n_surviving_from_baseline, na.rm = TRUE),
      baseline_surviving_area_m2 = sum(baseline_surviving_area_m2, na.rm = TRUE),
      .groups = "drop"
    ) %>%
    left_join(complete_plot_months, by = "plot") %>%
    filter(n_plot_sections == expected_plot_sections) %>%
    mutate(
      percent_cumulative_survival = 100 * n_surviving_from_baseline / n_baseline,
      ci = map2(n_surviving_from_baseline, n_baseline, outplant_binomial_percent_ci)
    ) %>%
    unnest_wider(ci) %>%
    rename(
      percent_cumulative_survival_low = percent_survival_low,
      percent_cumulative_survival_high = percent_survival_high
    ) %>%
    arrange(plot, month_order)
}

outplant_summarize_survival <- function(coral_intervals) {
  coral_intervals %>%
    group_by(
      plot, plot_section, plot_section_label, interval_order,
      month_start, month_end, month_start_date, month_end_date
    ) %>%
    summarise(
      n_start = sum(present_start, na.rm = TRUE),
      n_survived = sum(survived_interval, na.rm = TRUE),
      n_died = sum(died_interval, na.rm = TRUE),
      n_born = sum(born_interval, na.rm = TRUE),
      percent_survival = 100 * n_survived / n_start,
      .groups = "drop"
    ) %>%
    mutate(ci = map2(n_survived, n_start, outplant_binomial_percent_ci)) %>%
    unnest_wider(ci) %>%
    mutate(
      interval_label = str_c(
        format(month_start_date, "%d %b %Y"), " to ",
        format(month_end_date, "%d %b %Y")
      )
    ) %>%
    arrange(plot, plot_section, interval_order)
}

outplant_summarize_survival_by_plot <- function(section_survival) {
  section_survival %>%
    group_by(
      plot, interval_order, month_start, month_end,
      month_start_date, month_end_date, interval_label
    ) %>%
    summarise(
      plot_section = "all",
      plot_section_label = first(plot),
      n_start = sum(n_start, na.rm = TRUE),
      n_survived = sum(n_survived, na.rm = TRUE),
      n_died = sum(n_died, na.rm = TRUE),
      n_born = sum(n_born, na.rm = TRUE),
      .groups = "drop"
    ) %>%
    mutate(
      percent_survival = 100 * n_survived / n_start,
      ci = map2(n_survived, n_start, outplant_binomial_percent_ci)
    ) %>%
    unnest_wider(ci) %>%
    arrange(plot, interval_order)
}

outplant_summarize_species_survival <- function(coral_intervals) {
  coral_intervals %>%
    filter(!is.na(species)) %>%
    group_by(
      plot, plot_section, plot_section_label, interval_order,
      month_start, month_end, month_start_date, month_end_date, species
    ) %>%
    summarise(
      n_start = sum(present_start, na.rm = TRUE),
      n_survived = sum(survived_interval, na.rm = TRUE),
      n_died = sum(died_interval, na.rm = TRUE),
      percent_survival = 100 * n_survived / n_start,
      .groups = "drop"
    ) %>%
    mutate(ci = map2(n_survived, n_start, outplant_binomial_percent_ci)) %>%
    unnest_wider(ci) %>%
    mutate(
      interval_label = str_c(
        format(month_start_date, "%d %b %Y"), " to ",
        format(month_end_date, "%d %b %Y")
      )
    ) %>%
    arrange(plot, plot_section, interval_order, species)
}

outplant_summarize_species_survival_by_plot <- function(section_species_survival) {
  section_species_survival %>%
    group_by(
      plot, interval_order, month_start, month_end,
      month_start_date, month_end_date, interval_label, species
    ) %>%
    summarise(
      plot_section = "all",
      plot_section_label = first(plot),
      n_start = sum(n_start, na.rm = TRUE),
      n_survived = sum(n_survived, na.rm = TRUE),
      n_died = sum(n_died, na.rm = TRUE),
      .groups = "drop"
    ) %>%
    mutate(
      percent_survival = 100 * n_survived / n_start,
      ci = map2(n_survived, n_start, outplant_binomial_percent_ci)
    ) %>%
    unnest_wider(ci) %>%
    arrange(plot, interval_order, species)
}

outplant_build_master_tracking_dataset <- function(monthly_observations) {
  baseline_month_lookup <- monthly_observations %>%
    filter(present) %>%
    group_by(plot, plot_section, plot_section_label) %>%
    slice_min(month_order, n = 1, with_ties = FALSE) %>%
    ungroup() %>%
    transmute(
      plot,
      plot_section,
      plot_section_label,
      baseline_month_order = month_order
    )

  month_lookup <- monthly_observations %>%
    distinct(plot, plot_section, plot_section_label, month_order, month, survey_date) %>%
    inner_join(
      baseline_month_lookup,
      by = c("plot", "plot_section", "plot_section_label")
    ) %>%
    filter(month_order >= baseline_month_order) %>%
    arrange(plot, plot_section, month_order)

  baseline_genets <- monthly_observations %>%
    inner_join(
      baseline_month_lookup,
      by = c("plot", "plot_section", "plot_section_label")
    ) %>%
    filter(month_order == baseline_month_order, present) %>%
    select(plot, plot_section, plot_section_label, genet, baseline_species = species)

  baseline_tracking <- baseline_genets %>%
    inner_join(month_lookup, by = c("plot", "plot_section", "plot_section_label"), relationship = "many-to-many") %>%
    left_join(
      monthly_observations %>%
        select(
          plot, plot_section, month_order, month, genet, observation_source, species,
          survey_date, plot_area_m2, taglab_area_units, area, area_m2, present
        ),
      by = c("plot", "plot_section", "month_order", "month", "survey_date", "genet")
    ) %>%
    mutate(
      is_baseline_genet = TRUE,
      species = coalesce(species, baseline_species),
      present = replace_na(present, FALSE),
      area = replace_na(area, 0),
      area_m2 = replace_na(area_m2, 0)
    ) %>%
    arrange(plot, plot_section, genet, month_order) %>%
    group_by(plot, plot_section, genet) %>%
    mutate(
      surviving_from_baseline = cumall(present),
      died_from_baseline_this_month = lag(surviving_from_baseline, default = TRUE) & !surviving_from_baseline
    ) %>%
    ungroup()

  non_baseline_tracking <- monthly_observations %>%
    anti_join(baseline_genets, by = c("plot", "plot_section", "genet")) %>%
    mutate(
      baseline_species = NA_character_,
      is_baseline_genet = FALSE,
      surviving_from_baseline = NA,
      died_from_baseline_this_month = FALSE
    )

  bind_rows(baseline_tracking, non_baseline_tracking) %>%
    mutate(
      percent_cover_of_plot = 100 * area_m2 / plot_area_m2
    ) %>%
    select(
      plot, plot_section, plot_section_label, month_order, month, survey_date,
      observation_source, genet, species, is_baseline_genet, present,
      surviving_from_baseline,
      died_from_baseline_this_month, area, area_m2, plot_area_m2,
      percent_cover_of_plot, taglab_area_units
    ) %>%
    arrange(plot, plot_section, month_order, genet)
}

