# All-Coral Survey Config Files

Use one config CSV per plot and one row per source file. Section CSV exports
from the same survey share the plot, survey date, dimensions, and expected
sections. Combined Excel sheets remain supported: set `sheet` to the raw
annotation sheet name. Leave `sheet` blank for a CSV. Never configure section
CSVs and their combined workbook for the same survey: that counts areas twice.

Source files belong under `data_raw/All_Coral/Plot_<letter>/<year>/`.
`taglab_area_units` must be confirmed as `cm2`, `mm2`, or `m2`.
`plot_area_m2` is the confirmed denominator in square metres, supplied directly
rather than inferred from a rectangle. Plot A uses the user-confirmed 425.561 m².
`plot_length_m` and `plot_width_m` are optional descriptive fields; leave them
blank when unknown. Each future plot needs its own confirmed area.
Keep the full expected-section list separated by semicolons on every file row.
Missing sections are checked across all files for each plot and survey date.
Plots without supplied data retain header-only configs; they have no cover estimate.

The workflow is `R/04_all_coral_cover_workflow.R`. See
`data_raw/All_Coral/README.md` for source provenance and limitations.
