#' @noRd
.create_mock_data_v04_database_filter <- function(variables, databaseStart) {
  if (!is.null(databaseStart) && "databaseStart" %in% names(variables)) {
    return(databaseStart)
  }

  NULL
}

#' @noRd
.create_mock_data_v04_unsupported_variables <- function(spec) {
  unsupported <- vapply(spec$variables, function(variable) {
    # type = "formula" is supported end-to-end (#39, Phase A): baseline
    # generation skips it, evaluate_mock_formulas() computes it, and
    # postprocess_mock_data() applies its missing codes/garbage like any
    # other variable. A stray non-empty `formula` field on a NON-formula
    # variable is defensive fallback bait, not a supported feature.
    if (variable$type == "formula") {
      return(FALSE)
    }
    # type = "survival" is supported end-to-end (#40): both backends skip it,
    # generate_survival_dates() computes it, postprocess treats it as a date.
    if (variable$type == "survival") {
      return(FALSE)
    }

    formula <- variable$formula
    has_formula <- !is.null(formula) &&
      !(is.character(formula) && length(formula) == 1 && (is.na(formula) || trimws(formula) == ""))
    if (has_formula) {
      return(TRUE)
    }

    distribution <- tolower(variable$distribution %||% "uniform")
    if (variable$type == "continuous") {
      return(!distribution %in% c("uniform", "normal", "exponential"))
    }
    if (variable$type == "categorical") {
      return(FALSE)
    }
    if (variable$type == "date") {
      return(!(distribution == "uniform" && identical(variable$source_format %||% "analysis", "analysis")))
    }

    TRUE
  }, logical(1))

  names(spec$variables)[unsupported]
}

#' @noRd
.legacy_route_reasons <- function() {
  paste0(
    "It is used when validate = FALSE, when variable_details is NULL, when ",
    "only variable_details has a databaseStart column, or when another ",
    "variable uses a feature the v0.4 pipeline does not support. Run with ",
    "verbose = TRUE to see which."
  )
}

#' @noRd
.legacy_formula_variables <- function(enabled_vars, variable_details, databaseStart) {
  # Enabled variables with a non-blank mockFormula for the requested
  # database, using the same lookup as the v0.4 adapter's carve-out.
  if (is.null(variable_details) || !"mockFormula" %in% names(variable_details)) {
    return(character(0))
  }
  database <- if ("databaseStart" %in% names(variable_details)) databaseStart else NULL
  Filter(function(variable) {
    details <- .filter_recodeflow_details(variable_details, variable, database)
    !.is_blank(suppressWarnings(.details_mock_formula(details)))
  }, as.character(enabled_vars$variable))
}

#' @noRd
.has_survival_metadata <- function(variables) {
  # A row sets anchor, or carries survival parameters (followup_min,
  # followup_max, event_prop): the metadata describes survival dates.
  if ("anchor" %in% names(variables)) {
    anchors <- as.character(variables$anchor)
    if (any(!is.na(anchors) & trimws(anchors) != "")) {
      return(TRUE)
    }
  }
  survival_fields <- intersect(c("followup_min", "followup_max", "event_prop"), names(variables))
  any(vapply(survival_fields, function(field) {
    values <- as.character(variables[[field]])
    any(!is.na(values) & trimws(values) != "")
  }, logical(1)))
}

#' @noRd
.create_mock_data_v04_native_supported <- function(spec) {
  length(.create_mock_data_v04_unsupported_variables(spec)) == 0
}

#' @noRd
.create_mock_data_v04 <- function(databaseStart,
                                  variables,
                                  variable_details,
                                  n,
                                  seed,
                                  verbose = FALSE,
                                  skip = FALSE) {
  # Returns a list: `data`, or NULL if the legacy generator is needed, and
  # `skipped`, the records of the variables left out. The caller must then leave
  # them out of the legacy run too, and report them.
  if (!is.null(databaseStart) &&
      !"databaseStart" %in% names(variables) &&
      "databaseStart" %in% names(variable_details)) {
    if (isTRUE(verbose)) {
      message(
        "v0.4 mock_spec pipeline requires variable-level databaseStart when ",
        "detail-level databaseStart filtering is needed; using legacy ",
        "create_* dispatch."
      )
    }
    return(list(data = NULL, skipped = NULL))
  }

  # Survival dates are generated only by the v0.4 pipeline (ADR
  # v05-survival-dates D10): validate = FALSE would stop on anchored metadata
  # or silently drop survival dates, so it is not offered then.
  advice <- paste0(
    "Metadata validation failed while building the v0.4 specification. ",
    if (.has_survival_metadata(variables)) {
      paste0(
        "Fix the metadata as the message above describes. Survival dates ",
        "are generated only by the v0.4 pipeline, so validate = FALSE is ",
        "not a workaround for survival dates."
      )
    } else {
      paste0(
        "Fix the metadata (for exponential variables, supply a positive ",
        "'rate'), or call create_mock_data() with validate = FALSE to use ",
        "the legacy generator, which warns and substitutes a uniform draw ",
        "for invalid distribution parameters."
      )
    }
  )
  spec <- tryCatch(
    .recodeflow_spec(
      variables,
      variable_details,
      databaseStart = .create_mock_data_v04_database_filter(variables, databaseStart),
      advice = advice,
      skip = skip
    ),
    error = function(e) {
      # This error already carries the advice. Two tryCatch() handlers would
      # not work: the second would catch what the first re-raises.
      if (inherits(e, "mockdata_problems")) {
        stop(e)
      }
      stop(conditionMessage(e), "\n", advice, call. = FALSE)
    }
  )

  skipped <- attr(spec, "skipped", exact = TRUE)
  unsupported <- .create_mock_data_v04_unsupported_variables(spec)
  if (length(unsupported) > 0) {
    if (isTRUE(verbose)) {
      message(
        "v0.4 mock_spec pipeline does not yet support every requested ",
        "variable; using legacy create_* dispatch. Unsupported variable(s): ",
        paste(unsupported, collapse = ", ")
      )
    }
    return(list(data = NULL, skipped = skipped))
  }

  if (!is.null(skipped)) {
    .warn_skipped(skipped$problems, skipped$total)
  }

  if (isTRUE(verbose)) {
    message("Generating via v0.4 mock_spec pipeline.")
  }

  baseline <- generate_mock_data_native(spec, n = n, seed = seed)
  dated <- generate_survival_dates(baseline, spec, seed = seed)
  staged <- evaluate_mock_formulas(dated, spec, seed = seed)
  # Baseline generation, survival dates, formula evaluation, and
  # post-processing use distinct L'Ecuyer-CMRG sub-streams derived from the
  # single public seed (see .with_mock_seed / ADR v05-seed-contract), so all
  # four stages pass the same seed and select their own stage internally.
  # Survival precedes formulas so a mockFormula can use survival dates
  # (ADR v05-survival-dates D6).
  list(data = postprocess_mock_data(staged, spec, seed = seed), skipped = skipped)
}

#' Create mock data from configuration files
#'
#' @description
#' Main orchestrator function that generates complete mock datasets from
#' configuration files. Reads metadata, filters for enabled variables,
#' dispatches to type-specific create_* functions, and assembles results
#' into a complete data frame.
#'
#' @param databaseStart Character. The database identifier (e.g., "cchs2001_p", "minimal-example").
#'   Used to filter variables to those available in the specified database.
#' @param variables data.frame or character. Variable-level metadata containing:
#'   \itemize{
#'     \item \code{variable}: Variable names
#'     \item \code{variableType}: Variable type (Categorical/Continuous/Date)
#'     \item \code{role}: Role tags (enabled, predictor, outcome, etc.)
#'     \item \code{position}: Display order (optional)
#'     \item \code{database}: Database filter (optional)
#'   }
#'   Can also be a file path (character) to variables.csv.
#' @param variable_details data.frame or character. Detail-level metadata containing:
#'   \itemize{
#'     \item \code{variable}: Variable name (for joining)
#'     \item \code{recStart}: Category code/range or date interval
#'     \item \code{recEnd}: Classification (numeric code, "NA::a", "NA::b")
#'     \item \code{proportion}: Category proportion (for categorical)
#'     \item \code{catLabel}: Category label/description
#'   }
#'   Can also be a file path (character) to variable_details.csv.
#'   If NULL, uses simple fallback generation.
#' @param n Integer. Number of observations to generate (default 1000).
#'   `n = 0` is supported and returns a zero-row data frame with the full
#'   generated schema.
#' @param seed Integer. Optional random seed for reproducibility.
#' @param validate Logical. Whether to use strict generation checks (default
#'   TRUE). When TRUE, unsupported variable types and generator errors stop
#'   generation. When FALSE, those errors are converted to warnings and the
#'   affected variable is skipped.
#' @param verbose Logical. Whether to print progress messages (default FALSE).
#' @param column_names Character. `"harmonized"` (default) names each column
#'   after its `variable`. `"source"` uses the name in `variableStart`, which is
#'   the name `recodeflow::rec_with_table()` looks for. See Details.
#' @param on_problem Character. What to do when a variable cannot be generated.
#'   `"stop"` (default) tries every variable, then stops with one error that
#'   lists them all. `"skip"` returns the other variables, with one warning that
#'   names each skipped variable. With `validate = FALSE`, variables are always
#'   skipped.
#' @param log_file Character or `NULL` (default). Path of a run file to write.
#'   See Details.
#' @param missing_share Number from 0 up to, but not including, 1, or `NULL`
#'   (default). The share of values that are missing codes, for every variable
#'   that lists some and has no `proportion` of its own. See Details.
#'
#' @return Data frame with n rows and one column per enabled variable (fewer
#'   when `column_names = "source"` and variables share a source). When the
#'   v0.4 `mock_spec` path is used, the result also carries a
#'   `mockdata_diagnostics` attribute from [postprocess_mock_data()]. Problems
#'   are listed by [mock_data_problems()]. Legacy
#'   fallback paths return plain data frames without that attribute.
#'
#' @details
#' **v0.4.0 transition**: In strict mode, this function first attempts to use
#' the v0.4 `mock_spec` pipeline: [mock_spec_from_recodeflow()],
#' [generate_mock_data_native()], and [postprocess_mock_data()]. If the metadata
#' requests a feature not yet supported by the v0.4 native backend, it falls
#' back to the v0.3 `create_*` dispatch path so existing users can migrate
#' gradually.
#'
#' The wrapper deliberately stays on the legacy path when `validate = FALSE`,
#' when `variable_details = NULL`, when detail-level `databaseStart` filtering is
#' needed but the variables metadata has no `databaseStart` column, or when a
#' variable uses a feature not yet supported by the v0.4 native backend. Set
#' `verbose = TRUE` to see which path was chosen. Survival dates (rows that
#' set `anchor`) are generated only by the v0.4 pipeline: if the legacy path
#' is selected for metadata that sets `anchor`, `create_mock_data()` stops and
#' names the survival variables.
#'
#' **Problems**: Warnings are given once, at the end, and variables with the same
#' problem share a line. [mock_data_problems()] lists every problem as a data
#' frame, from the returned data or from the error, including any that came
#' before the error. With `on_problem = "skip"`, a
#' variable that needs a skipped variable, such as a formula that uses it, is
#' skipped too. If no variable is left, the function stops. With
#' `validate = FALSE` it returns a data frame without columns instead.
#'
#' **Run file**: With `log_file`, the function writes a text file that records the
#' settings, the seed, the MockData and R versions, a checksum of each worksheet,
#' and each problem. It is written even if the run stops. An earlier run file at
#' the same path is replaced, but any other file is an error. The file holds no
#' generated data. It may quote worksheet cells, such as a formula, and it gives
#' the names of worksheet files without their folders, so review it before you
#' share it. Read it with
#' `read.dcf(log_file, all = TRUE)`: the first row describes the run, and each
#' later row is one problem.
#'
#' **Share of missing codes**: A `proportion` column in the details sets the share
#' of each category and missing code. For a variable without one, set
#' `missing_share`. Its missing codes then have that share together, split equally
#' among their rows, and its valid rows share the rest equally. The rule is the
#' same for every type of variable. With the default, `NULL`, every row of a
#' categorical variable has the same weight, so missing codes can be half of the
#' values, and a continuous variable has no missing codes.
#' The number of people with a missing code is rounded once for each variable and
#' then divided among its codes, so a small sample may not have every code.
#'
#' In the v0.4 path, baseline generation and post-processing draw from distinct,
#' independent sub-streams derived from a single `seed`; output is reproducible
#' for a given seed and package version but changed in v0.5 (see NEWS).
#'
#' **v0.3.0 API**: This function follows the "recodeflow pattern" where it passes
#' full metadata data frames to create_* functions, which handle internal
#' filtering.
#'
#' **Generation process**:
#' \enumerate{
#'   \item Load metadata from file paths or accept data frames
#'   \item Filter for enabled variables (role has an exact "enabled" token)
#'   \item Generate within an isolated RNG sub-stream (if seeded), leaving the caller's RNG state untouched
#'   \item Loop through variables in position order:
#'     - Dispatch to create_cat_var, create_con_var, or create_date_var
#'     - Pass full metadata data frames (functions filter internally)
#'     - Merge result into data frame
#'   \item Return complete dataset
#' }
#'
#' **Source names**: With `column_names = "source"`, the name comes from
#' `variableStart` in `variable_details`, or in `variables` if the details have
#' none. An entry for the database (`cycle1::SMKA_1`) is used before a default
#' (`[SMK]`). A variable with a blank `variableStart`, or one that combines
#' several source variables, keeps its own name. Columns of numeric codes are
#' returned as numbers, as in survey files, because `rec_with_table()` reads a
#' factor by the position of its levels.
#'
#' When several variables share a source, one column is returned and a message
#' lists the others. Its values come from the variable that covers the most of the
#' codes that they all list, whatever the order of the worksheet. A warning names
#' any variable that cannot read some of the values, and any worksheet rows that
#' the column never reaches. A row counts as reached if one value falls inside its
#' range, so values near the ends of a long range may be absent. Variables that
#' have no valid values in common are an error.
#'
#' **Fallback mode**: If variable_details = NULL, uses simple default generators
#' for enabled variables (two-category categorical values, continuous values from
#' `[0, 100]`, and dates from 2000-01-01 to 2025-12-31).
#'
#' **Variable types supported**:
#' \itemize{
#'   \item \code{Categorical}: create_cat_var()
#'   \item \code{Continuous}: create_con_var()
#'   \item \code{Date}: create_date_var()
#' }
#'
#' **Configuration schema**: For complete documentation of all configuration columns,
#' see \code{vignette("reference-config", package = "MockData")}.
#'
#' @examples
#' # The packaged minimal example covers every variable type, including
#' # survival dates anchored on interview_date. It auto-normalizes some
#' # proportions, so warnings about that are expected.
#' mock_data <- create_mock_data(
#'   databaseStart = "minimal-example",
#'   variables = system.file("extdata/minimal-example/variables.csv",
#'     package = "MockData"
#'   ),
#'   variable_details = system.file("extdata/minimal-example/variable_details.csv",
#'     package = "MockData"
#'   ),
#'   n = 100,
#'   seed = 123
#' )
#' str(mock_data)
#'
#' # Columns with straightforward metadata generate cleanly:
#' head(mock_data[, c("age", "smoking", "interview_date")])
#'
#' # Fallback mode: no variable_details, simple default generators. Survival
#' # dates need the v0.4 pipeline, so drop the rows that set an anchor first.
#' fallback_variables <- read.csv(
#'   system.file("extdata/minimal-example/variables.csv", package = "MockData"),
#'   stringsAsFactors = FALSE,
#'   check.names = FALSE
#' )
#' mock_data <- create_mock_data(
#'   databaseStart = "minimal-example",
#'   variables = fallback_variables[fallback_variables$anchor == "", ],
#'   variable_details = NULL,
#'   n = 500
#' )
#'
#' @family generators
#' @family mock generation APIs
#' @seealso [mock_spec_from_recodeflow()], [generate_mock_data_native()],
#'   [postprocess_mock_data()], [generate_mock_data_simstudy()], [mock_spec()],
#'   [mock_data_problems()]
#' @export
create_mock_data <- function(databaseStart,
                             variables,
                             variable_details = NULL,
                             n = 1000,
                             seed = NULL,
                             validate = TRUE,
                             verbose = FALSE,
                             column_names = c("harmonized", "source"),
                             on_problem = c("stop", "skip"),
                             log_file = NULL,
                             missing_share = NULL) {

  if (!is.character(column_names) || !all(column_names %in% c("harmonized", "source"))) {
    stop("column_names must be \"harmonized\" or \"source\".", call. = FALSE)
  }
  column_names <- column_names[1]
  if (!is.character(on_problem) || !all(on_problem %in% c("stop", "skip"))) {
    stop("on_problem must be \"stop\" or \"skip\".", call. = FALSE)
  }
  on_problem <- on_problem[1]

  if (missing(databaseStart)) {
    stop(
      "databaseStart is required. Pass the database or cycle name that ",
      "matches your metadata's databaseStart values (e.g. \"cycle1\").",
      call. = FALSE
    )
  }
  .check_log_file(log_file)
  .check_missing_share(missing_share)

  finish <- function(status, problems, data) NULL
  if (!is.null(log_file)) {
    run <- list(
      Started = .utc_time(),
      Database = .log_database(databaseStart),
      Rows = .log_number(n),
      Seed = if (is.null(seed)) "none" else .log_number(seed),
      Validate = isTRUE(validate),
      `Column-names` = column_names,
      `On-problem` = on_problem,
      `Missing-share` = if (is.null(missing_share)) "none" else .log_number(missing_share)
    )
    worksheets <- list(variables = variables, variable_details = variable_details)
    finish <- function(status, problems, data) {
      .try_run_file(log_file, run, worksheets, status, problems, data)
    }
  }

  .with_problem_log(
    .generate_mock_data(
      databaseStart, variables, variable_details, n, seed, validate, verbose,
      column_names, on_problem, missing_share
    ),
    finish
  )
}

#' @noRd
# The work of create_mock_data(), once its settings are checked.
.generate_mock_data <- function(databaseStart, variables, variable_details, n,
                                seed, validate, verbose, column_names, on_problem,
                                missing_share = NULL) {

  # ========== LOAD METADATA ==========

  variables <- .load_metadata_df(variables, "variables", verbose = verbose)
  variable_details <- .load_metadata_df(
    variable_details, "variable_details", verbose = verbose
  )
  variable_details <- .fill_missing_share(variable_details, databaseStart, missing_share)
  if (is.null(variable_details) && verbose) {
    message("No details file provided - using simple fallback generation")
  }

  variables <- .migrate_garbage_aliases(variables)
  name_columns <- function(data) {
    if (column_names == "harmonized") return(data)
    .use_source_names(data, variables, variable_details, databaseStart)
  }

  # ========== VALIDATE INPUT ==========

  if (!is.numeric(n) || length(n) != 1 || is.na(n) || !is.finite(n) ||
      n < 0 || n != trunc(n)) {
    stop("n must be a non-negative whole number.", call. = FALSE)
  }

  if (!"variable" %in% names(variables)) {
    stop("variables must have a 'variable' column")
  }

  if (!"variableType" %in% names(variables)) {
    stop("variables must have a 'variableType' column")
  }

  # ========== v0.4 PIPELINE PATH ==========

  earlier <- NULL
  if (!isTRUE(validate)) {
    if (verbose) {
      message("validate = FALSE requested; using legacy create_* dispatch.")
    }
  } else if (is.null(variable_details)) {
    if (verbose) {
      message("variable_details = NULL; using legacy create_* fallback dispatch.")
    }
  } else {
    v04_result <- .create_mock_data_v04(
      databaseStart = databaseStart,
      variables = variables,
      variable_details = variable_details,
      n = n,
      seed = seed,
      verbose = verbose,
      skip = on_problem == "skip"
    )

    if (!is.null(v04_result$data)) {
      return(name_columns(v04_result$data))
    }
    earlier <- v04_result$skipped
    variables <- variables[!variables$variable %in% earlier$problems$where, , drop = FALSE]

    .inform_problem(
      "legacy_generator", NA_character_,
      "The legacy generator was used because a variable needs a feature the v0.4 pipeline does not support.",
      paste0(
        "Falling back to the legacy generator for an unsupported v0.4 feature; ",
        "for a given seed this produces different values than the v0.4 pipeline."
      )
    )
  }

  # ========== FILTER FOR ENABLED VARIABLES ==========

  if (verbose) message("Filtering for enabled variables...")

  # Filter for variables with exact "enabled" role token.
  if ("role" %in% names(variables)) {
    enabled_vars <- variables[.role_matches(variables$role, "enabled", ignore.case = TRUE), ]
  } else {
    # If no role column, assume all variables are enabled
    enabled_vars <- variables
  }

  # Variable-level databaseStart lists the databases a variable belongs to.
  # The v0.4 adapter honours it; the legacy path used only detail rows, so a
  # variable listed only for another database was generated here as random
  # values, and the formula and survival guards below stopped on it. Same
  # matcher and empty-means-all rule as the adapter.
  if ("databaseStart" %in% names(enabled_vars)) {
    enabled_vars <- .filter_recodeflow_by_database(enabled_vars, databaseStart, allow_empty = TRUE)
  }

  # Formula variables are computed only by the v0.4 pipeline; the legacy
  # dispatcher ignores mockFormula and would return unrelated random values,
  # or drop a DerivedVar:: variable, without saying so. Checked before the
  # derived exclusion below, which would otherwise hide DerivedVar:: rows.
  formula_vars <- .legacy_formula_variables(enabled_vars, variable_details, databaseStart)
  if (length(formula_vars) > 0) {
    stop(
      "Formula variable(s) ", paste(formula_vars, collapse = ", "),
      " (mockFormula set) are computed only by the v0.4 pipeline, but the ",
      "legacy generator was selected. ", .legacy_route_reasons(),
      call. = FALSE
    )
  }

  # Exclude derived variables (identified by DerivedVar:: and Func:: patterns)
  if (!is.null(variable_details)) {
    # Only the requested database's rows count, as in the v0.4 adapter (#70).
    database_details <- variable_details
    if ("databaseStart" %in% names(variable_details)) {
      database_details <- .filter_recodeflow_by_database(variable_details, databaseStart)
    }
    derived_vars <- identify_derived_vars(enabled_vars, database_details)

    if (length(derived_vars) > 0) {
      .inform_problem(
        "derived_left_out", derived_vars,
        "is derived, so it was left out for recodeflow to calculate.",
        paste0("Excluding ", length(derived_vars), " derived variable(s): ",
               paste(derived_vars, collapse = ", ")),
        show = verbose
      )

      # Filter out derived variables
      enabled_vars <- enabled_vars[!enabled_vars$variable %in% derived_vars, ]
    }
  }

  # ADR v05-survival-dates D10: the legacy dispatcher cannot build survival
  # dates from anchors (it would warn and drop them), so stop rather than
  # return plausible-looking partial survival data.
  if ("anchor" %in% names(enabled_vars)) {
    anchor_values <- as.character(enabled_vars$anchor)
    anchored <- enabled_vars$variable[
      !is.na(anchor_values) & trimws(anchor_values) != ""
    ]
    if (length(anchored) > 0) {
      stop(
        "Survival date variable(s) ", paste(anchored, collapse = ", "),
        " (anchor set) are generated only by the v0.4 pipeline, but the ",
        "legacy generator was selected. ", .legacy_route_reasons(),
        call. = FALSE
      )
    }
  }

  if (nrow(enabled_vars) == 0) {
    stop("No enabled non-derived variables found in configuration. ",
         "Add 'enabled' to the role column for variables you want to generate, ",
         "or ensure derived variables have raw dependencies.")
  }

  # NOTE: Database filtering now happens at detail-level (in create_* functions)
  # using the databaseStart column in variable_details.csv (recodeflow core pattern)

  # Sort by position if available
  if ("position" %in% names(enabled_vars) && any(!is.na(enabled_vars$position))) {
    enabled_vars <- enabled_vars[order(enabled_vars$position), ]
  }

  if (verbose) {
    message("Found ", nrow(enabled_vars), " enabled variable(s) for database '", databaseStart, "': ",
            paste(enabled_vars$variable, collapse = ", "))
  }

  # ========== GENERATE VARIABLES ==========

  if (verbose) message("Generating ", n, " observations...")

  # Initialize empty data frame
  df_mock <- data.frame(row.names = seq_len(n))
  skipped_vars <- character(0)

  # Failures are listed together after every variable has been tried. With
  # validate = FALSE they give a warning and never stop the run.
  failures <- earlier$problems
  fail <- function(variable, text, id) {
    skipped_vars <<- c(skipped_vars, variable)
    failures <<- rbind(failures, .record_problems(.as_problem(simpleError(text), variable, id)))
  }

  # rType → generator dispatch map. Keys double as the supported-rTypes list.
  generator_map <- list(
    factor    = create_cat_var,
    character = create_cat_var,
    logical   = create_cat_var,
    integer   = create_con_var,
    double    = create_con_var,
    numeric   = create_con_var,
    date      = create_date_var
  )

  # Generate variables in order
  .with_mock_seed(seed, stage = "baseline", {
  if (!is.null(seed) && verbose) message("Setting random seed: ", seed)
  for (i in seq_len(nrow(enabled_vars))) {
    var_row <- enabled_vars[i, ]
    var_name <- var_row$variable

    # Determine variable type for routing using rType (v0.2 schema)
    if ("rType" %in% names(var_row) && !is.na(var_row$rType) && var_row$rType != "") {
      var_type <- tolower(var_row$rType)
    } else {
      fail(var_name, paste0(
        "Variable '", var_name, "' is missing rType column. ",
        "All metadata must use v0.2 schema with rType column."
      ), "type_unsupported")
      next
    }

    if (verbose) {
      message("  [", i, "/", nrow(enabled_vars), "] Generating ",
              var_name, " (", var_type, ")")
    }

    if (!var_type %in% names(generator_map)) {
      fail(var_name, paste0(
        "Unknown variable type '", var_type, "' for variable '", var_name,
        "'. Supported rType values: ",
        paste(names(generator_map), collapse = ", "), "."
      ), "type_unsupported")
      var_data <- NULL
    } else {
      # Dispatch to type-specific generator
      var_data <- tryCatch({
        generator <- generator_map[[var_type]]
        generator(
          var = var_name,
          databaseStart = databaseStart,
          variables = variables,
          variable_details = variable_details,
          df_mock = df_mock,
          n = n,
          seed = NULL  # Global seed already set
        )
      }, error = function(e) {
        fail(
          var_name,
          paste0("Error generating variable '", var_name, "': ", conditionMessage(e)),
          if (inherits(e, "mockdata_problem")) e$problem$id else "other"
        )
        NULL
      })
    }

    # Merge into dataset if generation succeeded
    if (!is.null(var_data) && is.data.frame(var_data)) {
      # Add columns from var_data to df_mock
      for (col_name in names(var_data)) {
        df_mock[[col_name]] <- var_data[[col_name]]
      }
    } else if (is.null(var_data) && !var_name %in% names(df_mock)) {
      # Generators can return NULL without erroring (e.g. survival-date
      # preconditions not met, no valid categories). Track those so the
      # end-of-run summary reflects every absent column. The names(df_mock)
      # check keeps legitimate already-exists skips out of the summary.
      skipped_vars <- c(skipped_vars, var_name)
    }
  }
  })

  if (!is.null(failures)) {
    total <- earlier$total %||% nrow(enabled_vars)
    if (isTRUE(validate) && (on_problem == "stop" || ncol(df_mock) == 0L)) {
      .stop_for_problems(failures, total = total)
    }
    .warn_skipped(failures, total = total)
  }

  # An empty result is legitimate when every enabled variable was explicitly
  # tracked as skipped (e.g. validate = FALSE + an unsupported rType, warned
  # and recorded above). It is NOT legitimate when variables were enabled and
  # none were recorded as skipped - that combination can only happen if the
  # seed-scoping block above failed to propagate its assignments back to this
  # frame. Guard against the latter, not the former.
  if (ncol(df_mock) == 0L && nrow(enabled_vars) > 0L &&
      length(unique(skipped_vars)) < nrow(enabled_vars)) {
    stop(
      "Internal error: no variables were generated despite ", nrow(enabled_vars),
      " enabled variable(s), and not all were recorded as skipped. The ",
      "seed-scoping wrapper may have failed to propagate results to the ",
      "caller frame - please file a bug report.",
      call. = FALSE
    )
  }

  # ========== RETURN RESULT ==========

  if (verbose) {
    message("Mock data generation complete!")
    message("  Rows: ", nrow(df_mock))
    message("  Variables: ", ncol(df_mock))
  }

  # Fires in both modes: strict mode can also drop columns when a generator
  # returns NULL without erroring.
  if (length(skipped_vars) > 0) {
    skipped_vars <- unique(skipped_vars)
    message("Skipped variables during mock data generation: ",
            paste(skipped_vars, collapse = ", "))
  }

  return(name_columns(df_mock))
}
