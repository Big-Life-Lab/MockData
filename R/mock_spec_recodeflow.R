# ==============================================================================
# MockData v0.4 Recodeflow Adapter
# ==============================================================================
# Converts recodeflow-style variables and variable_details metadata into the
# normalized mock_spec representation.
# ==============================================================================

#' @noRd
# See also .load_metadata_df() (R/load_metadata.R): the legacy loader with
# read.csv default na.strings. The two differ intentionally.
.read_recodeflow_table <- function(x, label) {
  if (is.data.frame(x)) {
    return(x)
  }

  if (is.character(x) && length(x) == 1) {
    if (!file.exists(x)) {
      stop(label, " file does not exist: ", x, call. = FALSE)
    }
    # Pin CSV parsing so path inputs behave like data-frame inputs for the
    # recodeflow conventions MockData understands.
    return(read.csv(
      x,
      stringsAsFactors = FALSE,
      check.names = FALSE,
      na.strings = c("", "NA")
    ))
  }

  stop(label, " must be a data frame or a single CSV path.", call. = FALSE)
}

#' @noRd
.is_blank <- function(x) {
  is.null(x) || length(x) == 0 || is.na(x[1]) || trimws(as.character(x[1])) == ""
}

#' @noRd
.row_value <- function(row, name, default = NA) {
  if (!name %in% names(row)) {
    return(default)
  }

  value <- row[[name]][1]
  if (length(value) == 0) {
    return(default)
  }

  value
}

#' @noRd
.row_character <- function(row, name, default = NA_character_) {
  value <- .row_value(row, name, default)
  if (.is_blank(value)) {
    return(default)
  }
  as.character(value)
}

#' @noRd
.row_numeric <- function(row, name, default = NA_real_) {
  value <- .row_value(row, name, default)
  if (.is_blank(value)) {
    return(default)
  }

  numeric_value <- suppressWarnings(as.numeric(value))
  if (is.na(numeric_value)) {
    variable <- .row_character(row, "variable", "<unknown>")
    .stop_problem("number_unreadable", variable, paste0(
      "Column '", name, "' for variable '", variable,
      "' must be numeric; got '", as.character(value), "'."
    ))
  }

  numeric_value
}

#' @noRd
.recodeflow_required_columns <- function(data, required, label) {
  missing <- setdiff(required, names(data))
  if (length(missing) > 0) {
    stop(label, " is missing required column(s): ", paste(missing, collapse = ", "), call. = FALSE)
  }
}

#' @noRd
.filter_recodeflow_by_database <- function(data, databaseStart, allow_empty = TRUE) {
  if (is.null(databaseStart)) {
    return(data)
  }
  if (!"databaseStart" %in% names(data)) {
    stop(
      "databaseStart filtering was requested, but metadata has no 'databaseStart' column.",
      call. = FALSE
    )
  }

  # databaseStart fields are comma-separated tokens, not substrings; this keeps
  # cycles such as cchs2017 and cchs2017_2018_p distinct.
  data[.database_start_matches(data$databaseStart, databaseStart, allow_empty = allow_empty), , drop = FALSE]
}

#' @noRd
.check_missing_share <- function(missing_share) {
  if (is.null(missing_share)) {
    return(invisible())
  }
  if (!is.numeric(missing_share) || length(missing_share) != 1 ||
      is.na(missing_share) || missing_share < 0 || missing_share >= 1) {
    stop("missing_share must be one number from 0 up to, but not including, 1.", call. = FALSE)
  }
}

#' @noRd
# Give the missing codes of each variable one share (#71), by filling in the
# proportion column. Every later step already obeys that column, so categorical
# and continuous variables, and both generators, follow the same rule. A
# variable with any proportion of its own is left as it is. Only the rows of the
# requested database count. Garbage and "else" rows are not part of the sample.
# The column missingShareTotal keeps the whole share, because dividing it among
# the codes and rounding each one can lose or add people.
.fill_missing_share <- function(details, databaseStart, missing_share) {
  if (is.null(missing_share) || is.null(details) || nrow(details) == 0 ||
      !all(c("variable", "recStart", "recEnd") %in% names(details))) {
    return(details)
  }
  if (!"proportion" %in% names(details)) {
    details$proportion <- NA_real_
  }

  in_database <- if (is.null(databaseStart) || !"databaseStart" %in% names(details)) {
    rep(TRUE, nrow(details))
  } else {
    .database_start_matches(details$databaseStart, databaseStart, allow_empty = TRUE)
  }
  start <- trimws(as.character(details$recStart))
  sampled <- in_database & !is.na(start) & !start %in% c("", "else") &
    !grepl("^garbage_", start, ignore.case = TRUE)
  is_missing <- grepl("^NA::", details$recEnd)
  details$missingShareTotal <- NA_real_

  for (rows in split(which(sampled), details$variable[sampled])) {
    missing_rows <- rows[is_missing[rows]]
    valid_rows <- setdiff(rows, missing_rows)
    given <- !vapply(details$proportion[rows], .is_blank, logical(1))
    if (any(given) || length(missing_rows) == 0 || length(valid_rows) == 0) next
    details$missingShareTotal[rows] <- missing_share
    details$proportion[missing_rows] <- missing_share / length(missing_rows)
    details$proportion[valid_rows] <- (1 - missing_share) / length(valid_rows)
  }
  details
}

#' @noRd
.filter_recodeflow_details <- function(variable_details, variable, databaseStart) {
  if (is.null(variable_details)) {
    return(NULL)
  }

  details <- variable_details[variable_details$variable == variable, , drop = FALSE]
  .filter_recodeflow_by_database(details, databaseStart, allow_empty = TRUE)
}

#' @noRd
.recodeflow_variable_kind <- function(var_row) {
  rtype <- tolower(.row_character(var_row, "rType", ""))
  variable_type <- tolower(.row_character(var_row, "variableType", ""))

  if (rtype == "date" || variable_type == "date") {
    # A non-blank anchor makes a date a survival date (#40, ADR D3).
    if (!.is_blank(.row_character(var_row, "anchor", ""))) {
      return("survival")
    }
    return("date")
  }
  if (variable_type == "categorical" || rtype %in% c("factor", "character", "logical")) {
    return("categorical")
  }
  if (variable_type == "continuous" || rtype %in% c("integer", "double", "numeric")) {
    return("continuous")
  }

  .stop_problem("type_unsupported", .row_character(var_row, "variable", "<unknown>"), paste0(
    "has unsupported variableType/rType combination: variableType = '",
    variable_type, "', rType = '", rtype, "'."
  ))
}

#' @noRd
.recodeflow_rtype <- function(var_row, kind) {
  rtype <- tolower(.row_character(var_row, "rType", ""))
  if (rtype != "") {
    if (rtype == "numeric") {
      return("double")
    }
    return(rtype)
  }

  switch(
    kind,
    continuous = "double",
    categorical = "factor",
    date = "date",
    survival = "date"
  )
}

#' @noRd
.parse_single_date <- function(value) {
  if (.is_blank(value)) {
    return(NULL)
  }

  parsed <- parse_range_notation(paste0("[", value, ",", value, "]"))
  if (!is.null(parsed) && identical(parsed$type, "date")) {
    return(c(parsed$min, parsed$max))
  }

  NULL
}

#' @noRd
.recodeflow_valid_rows <- function(details) {
  if (is.null(details) || nrow(details) == 0) {
    return(details)
  }

  rec_start <- as.character(details$recStart)
  rec_end <- if ("recEnd" %in% names(details)) as.character(details$recEnd) else rep("", nrow(details))

  # Functional and derived rows live in recStart; recEnd carries missing-code
  # semantics such as NA::a / NA::b.
  keep <- !is.na(rec_start) &
    rec_start != "" &
    rec_start != "else" &
    !grepl("^garbage_", rec_start, ignore.case = TRUE) &
    !grepl("^NA::", rec_end) &
    !grepl("^DerivedVar::", rec_start) &
    !grepl("^Func::", rec_start)

  details[keep, , drop = FALSE]
}

#' @noRd
.recodeflow_range <- function(details, variable, kind) {
  valid_rows <- .recodeflow_valid_rows(details)
  if (is.null(valid_rows) || nrow(valid_rows) == 0) {
    .stop_problem(
      "range_missing", variable,
      "has no valid recodeflow detail rows for range extraction.",
      cause = if (is.null(details) || nrow(details) == 0) {
        "variable_details has no matching rows."
      } else {
        "variable_details has only missing codes, 'else' or derived rows."
      },
      action = .range_advice(kind)
    )
  }

  for (i in seq_len(nrow(valid_rows))) {
    rec_start <- valid_rows$recStart[i]
    parsed <- parse_range_notation(rec_start)

    if (kind == "date") {
      if (!is.null(parsed) && identical(parsed$type, "date")) {
        return(c(parsed$min, parsed$max))
      }

      single_date <- .parse_single_date(rec_start)
      if (!is.null(single_date)) {
        return(single_date)
      }
    } else {
      if (!is.null(parsed) && parsed$type %in% c("integer", "continuous", "single_value")) {
        return(c(parsed$min, parsed$max))
      }
    }
  }

  found <- unique(as.character(valid_rows$recStart))
  .stop_problem(
    "range_unreadable", variable,
    paste0("has no parseable ", kind, " range in recStart."),
    cause = paste0(
      "recStart is ", paste0("'", head(found, 3), "'", collapse = ", "),
      if (length(found) > 3) paste0(" and ", length(found) - 3, " more"), "."
    ),
    action = .range_advice(kind)
  )
}

#' @noRd
.range_advice <- function(kind) {
  example <- if (kind == "date") "[2001-01-01,2001-12-31]" else "[0,100]"
  paste0("Add a row with the range of valid values, such as ", example, ".")
}

# Largest number of codes that one decimal range may expand to.
.max_missing_codes <- 1000

#' @noRd
# The codes in a closed decimal range, at the precision written: "[99.7,99.9]"
# gives 99.7, 99.8 and 99.9. Counting in whole units and rounding avoids
# floating-point error. Returns NULL if the codes cannot be listed.
.decimal_range_codes <- function(code) {
  ends <- trimws(strsplit(gsub("^\\[|\\]$", "", code), "[,;]")[[1]])
  if (!grepl("^\\[.*\\]$", code) || length(ends) != 2 ||
      !all(grepl("^-?[0-9]+(\\.[0-9]+)?$", ends))) {
    return(NULL)
  }
  digits <- max(nchar(sub("^[^.]*\\.?", "", ends)))
  units <- round(as.numeric(ends) * 10^digits)
  if (units[2] < units[1] || units[2] - units[1] >= .max_missing_codes) {
    return(NULL)
  }
  as.character(round(seq(units[1], units[2]) / 10^digits, digits))
}

#' @noRd
.expand_range_missing_codes <- function(codes, proportions, variable, rtype = "double") {
  # #58, #69: recodeflow writes grouped missing codes in range notation, e.g.
  # "[997,999]" or "[999.97,999.99]" for don't know / refusal / not stated.
  # Expand the range into its individual codes, splitting the row's proportion
  # equally (the legacy generators draw uniformly within the range). Any other
  # bracketed code cannot be inserted as a value, so fail naming the variable
  # rather than writing the literal string into the data.
  codes <- as.character(codes)
  stop_decimal <- function(code) {
    .stop_problem("missing_code_rounded", variable, paste0(
      "has decimal missing codes '", code,
      "', but its rType is integer, so they would be rounded. ",
      "Use rType = \"double\", or write whole-number codes."
    ))
  }
  expanded_codes <- character(0)
  expanded_proportions <- numeric(0)
  for (i in seq_along(codes)) {
    code <- trimws(codes[i])
    if (!startsWith(code, "[") && !startsWith(code, "(")) {
      number <- suppressWarnings(as.numeric(code))
      if (rtype == "integer" && !is.na(number) && number != trunc(number)) {
        stop_decimal(code)
      }
      expanded_codes <- c(expanded_codes, code)
      expanded_proportions <- c(expanded_proportions, proportions[i])
      next
    }
    parsed <- parse_range_notation(code)
    is_integer <- !is.null(parsed) && identical(parsed$type, "integer")
    # "[997.0,999.0]" parses as whole numbers, but it was written in tenths. An
    # integer variable cannot hold tenths, so it keeps the whole numbers.
    whole_codes <- is_integer && (rtype == "integer" || !grepl(".", code, fixed = TRUE))
    values <- if (whole_codes) as.character(parsed$values) else .decimal_range_codes(code)
    if (length(values) == 0) {
      .stop_problem("missing_code_unlistable", variable, paste0(
        "has a range missing code '", code,
        "' that cannot be listed as separate codes. Write it as a closed ",
        "range such as [997,999] or [999.7,999.9], with at most ",
        .max_missing_codes, " decimal codes, or list each code on its own row."
      ))
    }
    if (!is_integer && rtype == "integer") {
      stop_decimal(code)
    }
    expanded_codes <- c(expanded_codes, values)
    expanded_proportions <- c(
      expanded_proportions,
      rep(proportions[i] / length(values), length(values))
    )
  }
  list(codes = expanded_codes, proportions = expanded_proportions)
}

# Largest number of codes drawn from one category range.
.max_category_codes <- 100

#' @noRd
# Codes inside a category range such as "[3,5]", "[3,6)" or "[0.5,1.5)", at the
# precision written, or whole numbers if `whole` is TRUE. A range with more
# codes than the limit gives evenly spaced ones, and an unbounded range gives
# the code at its finite end. Text that is not a numeric range is returned as it
# is. A range with nothing inside it gives character(0). Open ends are left out
# before the limit is applied, so that the limit cannot remove other codes.
.category_range_codes <- function(code, whole = FALSE) {
  number <- "(-?(?:[0-9]+\\.?[0-9]*|\\.[0-9]+|[Ii]nf))"
  pattern <- paste0("^([[(])\\s*", number, "\\s*[,;]\\s*", number, "\\s*([])])$")
  parts <- regmatches(code, regexec(pattern, code, perl = TRUE))[[1]]
  if (length(parts) == 0) {
    return(code)
  }
  ends <- as.numeric(parts[3:4])
  open <- c(parts[2] == "(", parts[5] == ")")
  if (all(is.infinite(ends)) || ends[2] < ends[1] || (ends[1] == ends[2] && any(open))) {
    return(character(0))
  }
  digits <- max(nchar(sub("^[^.]*\\.?", "", parts[3:4][is.finite(ends)])))

  # "(3,4)" has no whole number inside it, so try finer steps if allowed.
  for (places in if (whole) 0 else digits + 0:2) {
    # The ends are written with `digits` decimals, so they are a whole number of
    # steps. round() removes the error in products such as 0.07 * 100.
    steps_to_ends <- if (whole) ends else round(ends * 10^places)
    units <- c(ceiling(steps_to_ends[1]), floor(steps_to_ends[2]))
    units <- units + c(1, -1) * (open & units == steps_to_ends)
    if (is.infinite(ends[1])) units[1] <- units[2]
    if (is.infinite(ends[2])) units[2] <- units[1]
    if (units[1] > units[2]) next
    steps <- if (units[2] - units[1] < .max_category_codes) {
      seq(units[1], units[2])
    } else {
      round(seq(units[1], units[2], length.out = .max_category_codes))
    }
    return(unique(formatC(steps / 10^places, format = "f", digits = places, drop0trailing = TRUE)))
  }
  character(0)
}

#' @noRd
# Replace category ranges by their codes (#68). Each row's proportion is shared
# equally among its codes. A missing code inside a range is not a valid code. If
# every code is a number, they are compared as numbers, so "2.0" is the code "2".
.expand_category_codes <- function(categories, proportions, missing_codes, variable, rtype) {
  categories <- trimws(as.character(categories))
  whole <- rtype == "integer"
  is_range <- !vapply(categories, function(category) {
    identical(.category_range_codes(category, whole), category)
  }, logical(1))
  codes <- lapply(categories, function(category) {
    values <- .category_range_codes(category, whole)
    if (identical(values, category)) {
      return(category)
    }
    if (length(values) == 0) {
      .stop_problem("category_range_empty", variable, paste0(
        "has a category range '", category, "' with no ",
        if (whole) "whole number" else "values", " inside it."
      ))
    }
    numbers <- suppressWarnings(as.numeric(c(categories[!is_range], missing_codes)))
    valid <- if (anyNA(numbers)) {
      values[!values %in% missing_codes]
    } else {
      values[!as.numeric(values) %in% as.numeric(missing_codes)]
    }
    if (length(valid) == 0) {
      .stop_problem("category_range_empty", variable, paste0(
        "has a category range '", category,
        "' in which every code is also one of its missing codes."
      ))
    }
    valid
  })
  shares <- rep(proportions / lengths(codes), lengths(codes))
  codes <- unlist(codes)
  levels <- unique(codes)
  list(
    levels = levels,
    proportions = vapply(levels, function(level) sum(shares[codes == level]), numeric(1), USE.NAMES = FALSE)
  )
}

#' @noRd
.recodeflow_missing <- function(details, variable = "<unknown>", rtype = "double") {
  if (is.null(details) || nrow(details) == 0 || !"recEnd" %in% names(details)) {
    return(list(codes = character(0), proportions = numeric(0)))
  }

  is_missing <- grepl("^NA::", details$recEnd) &
    !is.na(details$recStart) &
    details$recStart != "" &
    details$recStart != "else"

  missing_rows <- details[is_missing, , drop = FALSE]
  if (nrow(missing_rows) == 0) {
    return(list(codes = character(0), proportions = numeric(0)))
  }

  proportions <- if ("proportion" %in% names(missing_rows)) missing_rows$proportion else rep(NA_real_, nrow(missing_rows))
  proportions[is.na(proportions)] <- 0

  .expand_range_missing_codes(
    missing_rows$recStart,
    as.numeric(proportions),
    variable,
    rtype
  )
}

#' @noRd
# Formula-derived variables (#39, Phase A). A variable's mockFormula is a
# variable-level fact but is stored row-level on variable_details (ADR
# v05-formula-evaluator D1(a)): a variable's details may span multiple rows
# (e.g. one DerivedVar:: row plus missing-code rows), so read the first
# non-blank mockFormula among them. Returns "" when the column is absent or
# every value is blank/NA.
.details_mock_formula <- function(details) {
  if (is.null(details) || nrow(details) == 0 || !"mockFormula" %in% names(details)) {
    return("")
  }

  values <- as.character(details$mockFormula)
  values <- values[!vapply(values, .is_blank, logical(1))]
  if (length(values) == 0) {
    return("")
  }

  # Warn if there are conflicting (distinct) mockFormula values
  if (length(unique(values)) > 1) {
    .warn_problem(
      "formula_conflict", as.character(details$variable[1]),
      paste0(
        "has conflicting mockFormula values across detail rows; using the first: '",
        trimws(values[1]), "'."
      ),
      action = "Write the formula on one row, or make the rows agree."
    )
  }

  trimws(values[1])
}

#' @noRd
.recodeflow_distribution <- function(var_row, details) {
  distribution <- tolower(.row_character(var_row, "distribution", ""))
  if (distribution != "") {
    return(distribution)
  }

  params <- tryCatch(
    extract_distribution_params(details),
    error = function(e) {
      .warn_problem(
        "distribution_unreadable", .row_character(var_row, "variable", "<unknown>"),
        "has a distribution that could not be read from its details, so uniform was used.",
        cause = conditionMessage(e)
      )
      list(distribution = "uniform")
    }
  )
  params$distribution %||% "uniform"
}

#' @noRd
.recodeflow_garbage_rules <- function(var_row) {
  rules <- list()

  low_prop <- .row_numeric(var_row, "garbage_low_prop")
  low_range <- .row_character(var_row, "garbage_low_range", "")
  if (low_range == "[;]") {
    low_range <- ""
  }
  if ((!is.na(low_prop) && low_prop != 0) || low_range != "") {
    rules$low <- list(proportion = low_prop, range = low_range)
  }

  high_prop <- .row_numeric(var_row, "garbage_high_prop")
  high_range <- .row_character(var_row, "garbage_high_range", "")
  if (high_range == "[;]") {
    high_range <- ""
  }
  if ((!is.na(high_prop) && high_prop != 0) || high_range != "") {
    rules$high <- list(proportion = high_prop, range = high_range)
  }

  rules
}

#' @noRd
.recodeflow_provenance <- function(variable, databaseStart = NULL) {
  provenance <- list(adapter = "recodeflow", source = variable)
  if (!is.null(databaseStart)) {
    provenance$databaseStart <- paste(databaseStart, collapse = ",")
  }
  provenance
}

#' @noRd
.recodeflow_to_spec_variable <- function(var_row, details, databaseStart) {
  variable <- .row_character(var_row, "variable")
  kind <- .recodeflow_variable_kind(var_row)
  rtype <- .recodeflow_rtype(var_row, kind)
  provenance <- .recodeflow_provenance(variable, databaseStart)
  missing <- .recodeflow_missing(details, variable, rtype)
  garbage_rules <- .recodeflow_garbage_rules(var_row)

  # Formula-type construction takes precedence over the kind dispatch below
  # (#39, Phase A, ADR D1(a)/D6): a non-blank mockFormula on the variable's
  # detail rows means it is generated by evaluate_mock_formulas(), regardless
  # of what variableType/rType the row otherwise declares. Missing-code and
  # garbage settings are reused as-is so postprocess behaves identically to
  # any other variable.
  mock_formula <- .details_mock_formula(details)
  if (!.is_blank(mock_formula)) {
    return(mock_spec_formula(
      name = variable,
      formula = mock_formula,
      rtype = rtype,
      missing_codes = missing$codes,
      missing_proportions = missing$proportions,
      garbage_rules = garbage_rules,
      provenance = provenance,
      model_hint = "native"
    ))
  }

  if (kind == "categorical") {
    proportions <- extract_proportions(details, variable_name = variable)
    if (length(proportions$categories) == 0) {
      .stop_problem("levels_missing", variable, "has no valid categorical levels.")
    }
    categorical_missing <- .expand_range_missing_codes(
      names(proportions$missing),
      as.numeric(unlist(proportions$missing, use.names = FALSE)),
      variable,
      rtype
    )
    valid <- .expand_category_codes(
      proportions$categories, proportions$category_proportions,
      categorical_missing$codes, variable, rtype
    )

    return(mock_spec_categorical(
      name = variable,
      levels = valid$levels,
      proportions = valid$proportions,
      rtype = rtype,
      missing_codes = categorical_missing$codes,
      missing_proportions = categorical_missing$proportions,
      garbage_rules = garbage_rules,
      provenance = provenance,
      model_hint = "native"
    ))
  }

  if (kind == "continuous") {
    distribution <- .recodeflow_distribution(var_row, details)

    return(mock_spec_continuous(
      name = variable,
      range = .recodeflow_range(details, variable, "continuous"),
      distribution = distribution,
      mean = .row_numeric(var_row, "mean"),
      sd = .row_numeric(var_row, "sd"),
      rate = .row_numeric(var_row, "rate"),
      rtype = rtype,
      missing_codes = missing$codes,
      missing_proportions = missing$proportions,
      garbage_rules = garbage_rules,
      provenance = provenance,
      model_hint = "native"
    ))
  }

  if (kind == "survival") {
    return(mock_spec_survival(
      name = variable,
      anchor = .row_character(var_row, "anchor"),
      censored_by = .row_character(var_row, "censored_by", NULL),
      followup_min = .row_numeric(var_row, "followup_min"),
      followup_max = .row_numeric(var_row, "followup_max"),
      event_prop = .row_numeric(var_row, "event_prop"),
      distribution = .recodeflow_distribution(var_row, details),
      shape = .row_numeric(var_row, "shape"),
      rate = .row_numeric(var_row, "rate"),
      source_format = .row_character(var_row, "sourceFormat", "analysis"),
      missing_codes = missing$codes,
      missing_proportions = missing$proportions,
      garbage_rules = garbage_rules,
      provenance = provenance
    ))
  }

  # ADR v05-survival-dates D3: survival parameters without an anchor were
  # silently dropped or generated as a plain calendar date before #40.
  survival_fields <- c("followup_min", "followup_max", "event_prop")
  present <- survival_fields[!vapply(survival_fields, function(field) {
    is.na(.row_numeric(var_row, field))
  }, logical(1))]
  if (length(present) > 0) {
    .stop_problem("anchor_missing", variable, paste0(
      "Date variable '", variable, "' has survival parameter(s) ",
      paste(present, collapse = ", "), " but no anchor. Add anchor = ",
      "\"<entry-date variable>\" to its variables row to generate it as a ",
      "survival date, or remove the survival parameters."
    ))
  }

  source_format <- .row_character(var_row, "sourceFormat", "analysis")

  .new_mock_spec_variable(
    name = variable,
    type = "date",
    rtype = rtype,
    distribution = .recodeflow_distribution(var_row, details),
    range = .recodeflow_range(details, variable, "date"),
    source_format = source_format,
    missing_codes = missing$codes,
    missing_proportions = missing$proportions,
    garbage_rules = garbage_rules,
    provenance = provenance,
    model_hint = "native-postprocess",
    rate = .row_numeric(var_row, "rate"),
    shape = .row_numeric(var_row, "shape")
  )
}

#' Convert recodeflow metadata to a MockData specification
#'
#' `mock_spec_from_recodeflow()` adapts recodeflow-style `variables` and
#' `variable_details` metadata into the normalized v0.4 `mock_spec` shape. It
#' returns a validated specification; it does not generate data.
#'
#' @details
#' This adapter preserves recodeflow semantics instead of treating metadata as a
#' generic table. It uses exact role and `databaseStart` token matching, parses
#' valid ranges from `recStart`, classifies missing codes from `recEnd` values
#' that begin with `NA::` (expanding a range such as `[997,999]` or
#' `[999.97,999.99]` into its individual codes, at the number of decimals
#' written, with the row's proportion split equally), expands category ranges
#' such as `[3,5]` or `[3,6)` into codes in the same way (at most 100 evenly
#' spaced codes for each range), preserves other
#' categorical levels and proportions, carries
#' `garbage_*` settings into `garbage_rules`, and builds a survival date
#' ([mock_spec_survival()]) from any date row that sets `anchor`, reading
#' `censored_by`, `followup_min`, `followup_max`, `event_prop`, `distribution`,
#' `shape` and `rate`. A date row with survival parameters but no `anchor` is
#' an error.
#'
#' A decimal missing code on a variable with `rType = "integer"` is an error even
#' when its proportion is zero, because the worksheet disagrees with itself.
#' [mock_continuous()] stops only for codes that could be drawn.
#'
#' By default, variables identified by `DerivedVar::` or `Func::` rows are
#' excluded because they should be evaluated after raw mock variables are
#' generated. When `databaseStart` is given, only that database's rows count, so
#' a variable that is derived in another database is still included. Set `exclude_derived = FALSE` only when you want those rows to
#' appear in the adapter input and fail or be handled by later formula support.
#'
#' Every variable is tried before the function stops, and one error lists all
#' those that cannot be generated, with variables that share a problem on one
#' line. The error has class `mockdata_problems`. Its
#' `problems` element is a data frame with one row per problem, described in
#' [mock_data_problems()].
#'
#' The list covers what can be checked from the worksheets, one variable at a
#' time: variable types, ranges, categories, missing codes, proportions,
#' distributions, garbage settings and whether a formula can be read. Two kinds
#' of problem are found later. Checks that compare variables, such as whether an
#' `anchor` exists, run once every variable is valid on its own. Problems that
#' appear only while data are drawn, such as a formula that fails, stop at the
#' first.
#'
#' CSV path inputs are read with `stringsAsFactors = FALSE`,
#' `check.names = FALSE`, and `na.strings = c("", "NA")` so path-based inputs
#' preserve recodeflow column names and treat blank metadata cells like missing
#' values. The adapter normalizes `rType = "numeric"` to `"double"` to match
#' the v0.4 `mock_spec` type vocabulary.
#'
#' @param variables Data frame or CSV path for recodeflow-style `variables`
#'   metadata.
#' @param variable_details Data frame, CSV path, or `NULL` for recodeflow-style
#'   `variable_details` metadata.
#' @param databaseStart Optional database/cycle token used to filter metadata by
#'   exact comma-separated `databaseStart` values.
#' @param role Character vector of role tokens to include. Defaults to
#'   `"enabled"`. Use `NULL` to skip role filtering.
#' @param exclude_derived Logical. If `TRUE`, exclude variables identified by
#'   `DerivedVar::` or `Func::` rows in `variable_details`.
#' @param spec_version Character version of the specification shape.
#' @param model_hint Backend hint for the returned specification.
#' @param missing_share Number from 0 up to, but not including, 1, or `NULL`
#'   (default). The share of values that are missing codes, for every variable
#'   that lists some and has no `proportion` of its own. See Details of
#'   [create_mock_data()].
#'
#' @return A validated `mock_spec` object.
#' @family mock specification APIs
#' @seealso [mock_spec()], [mock_continuous()], [mock_categorical()],
#'   [mock_date()], [generate_mock_data_native()], [postprocess_mock_data()]
#'
#' @examples
#' variables <- data.frame(
#'   variable = "age",
#'   variableType = "Continuous",
#'   rType = "integer",
#'   role = "enabled",
#'   distribution = "uniform"
#' )
#' details <- data.frame(
#'   variable = "age",
#'   recStart = "[18, 85]",
#'   recEnd = "copy",
#'   proportion = 1
#' )
#' spec <- mock_spec_from_recodeflow(variables, details)
#' validate_mock_spec(spec)
#'
#' variables_file <- tempfile(fileext = ".csv")
#' details_file <- tempfile(fileext = ".csv")
#' write.csv(variables, variables_file, row.names = FALSE)
#' write.csv(details, details_file, row.names = FALSE)
#' spec_from_files <- mock_spec_from_recodeflow(variables_file, details_file)
#'
#' @export
mock_spec_from_recodeflow <- function(variables,
                                      variable_details = NULL,
                                      databaseStart = NULL,
                                      role = "enabled",
                                      exclude_derived = TRUE,
                                      spec_version = .mock_spec_version,
                                      model_hint = "auto",
                                      missing_share = NULL) {
  .check_missing_share(missing_share)
  if (!is.null(variable_details)) {
    variable_details <- .read_recodeflow_table(variable_details, "variable_details")
    variable_details <- .fill_missing_share(variable_details, databaseStart, missing_share)
  }
  .recodeflow_spec(
    variables, variable_details, databaseStart, role, exclude_derived,
    spec_version, model_hint
  )
}

#' @noRd
# Body of mock_spec_from_recodeflow(). `advice` is added after the list of
# problems, so that create_mock_data() can mention its own arguments. With
# skip = TRUE, variables that cannot be generated are left out, and their
# problems are returned in the "skipped" attribute. The caller must report them.
.recodeflow_spec <- function(variables,
                             variable_details,
                             databaseStart,
                             role = "enabled",
                             exclude_derived = TRUE,
                             spec_version = .mock_spec_version,
                             model_hint = "auto",
                             advice = NULL,
                             skip = FALSE) {
  variables <- .read_recodeflow_table(variables, "variables")
  variables <- .migrate_garbage_aliases(variables)
  .recodeflow_required_columns(variables, "variable", "variables")

  if (!is.null(variable_details)) {
    variable_details <- .read_recodeflow_table(variable_details, "variable_details")
    .recodeflow_required_columns(variable_details, c("variable", "recStart"), "variable_details")
  }

  if (!is.null(role)) {
    if (!"role" %in% names(variables)) {
      stop("variables must have a 'role' column when role filtering is requested.", call. = FALSE)
    }
    variables <- variables[.role_matches(variables$role, role, ignore.case = TRUE), , drop = FALSE]
  }

  variables <- .filter_recodeflow_by_database(variables, databaseStart, allow_empty = TRUE)

  if (nrow(variables) == 0) {
    stop("No variables matched the requested role/database filters.", call. = FALSE)
  }

  if (isTRUE(exclude_derived) && !is.null(variable_details)) {
    # A variable can be derived in one database and asked directly in another
    # (#70), so only the requested database's rows count.
    derived <- identify_derived_vars(
      variables,
      .filter_recodeflow_by_database(variable_details, databaseStart)
    )

    # D6 carve-out (#39, Phase A): a DerivedVar::/Func:: variable carrying a
    # non-blank mockFormula is intentionally generated by
    # evaluate_mock_formulas(), not excluded here. Bare DerivedVar::/Func::
    # rows (no mockFormula) keep today's exclude-and-defer-to-recodeflow
    # behaviour unchanged.
    has_mock_formula <- vapply(derived, function(v) {
      !.is_blank(.details_mock_formula(
        .filter_recodeflow_details(variable_details, v, databaseStart)
      ))
    }, logical(1))
    derived <- derived[!has_mock_formula]

    removed <- intersect(variables$variable, derived)
    if (length(removed) > 0) {
      .inform_problem(
        "derived_left_out", removed,
        "is derived, so it was left out for recodeflow to calculate.",
        paste0("Excluding derived recodeflow variable(s): ", paste(removed, collapse = ", "))
      )
    }
    variables <- variables[!variables$variable %in% derived, , drop = FALSE]
  }

  if (nrow(variables) == 0) {
    stop("No non-derived variables remain after filtering.", call. = FALSE)
  }

  # Try every variable before stopping, so one error can list all of them (#72).
  problems <- vector("list", nrow(variables))
  spec_variables <- lapply(seq_len(nrow(variables)), function(i) {
    var_row <- variables[i, , drop = FALSE]
    name <- .row_character(var_row, "variable", paste("row", i))
    tryCatch(
      {
        details <- .filter_recodeflow_details(variable_details, var_row$variable[1], databaseStart)
        spec_variable <- .recodeflow_to_spec_variable(var_row, details, databaseStart)
        share <- if (is.null(details)) NULL else unique(stats::na.omit(details[["missingShareTotal"]]))
        if (length(share) == 1) spec_variable$missing_total <- share
        invalid <- .validate_mock_spec_variable(spec_variable)
        if (length(invalid) > 0) {
          problems[[i]] <<- .validation_problems(invalid, name)
        }
        spec_variable
      },
      error = function(e) {
        problems[[i]] <<- .as_problem(e, name)
        NULL
      }
    )
  })
  spec_variables <- spec_variables[lengths(problems) == 0]
  problems <- do.call(rbind, problems)
  if (!is.null(problems)) {
    if (skip) {
      result <- .skip_dependents(spec_variables, problems)
      spec_variables <- result$variables
      problems <- result$problems
    }
    if (!skip || length(spec_variables) == 0) {
      .stop_for_problems(problems, total = nrow(variables), advice = advice)
    }
    .record_problems(problems)
  }

  provenance <- list(adapter = "recodeflow", source = "variables+variable_details")
  if (!is.null(databaseStart)) {
    provenance$databaseStart <- paste(databaseStart, collapse = ",")
  }
  if (!is.null(role)) {
    provenance$role <- paste(role, collapse = ",")
  }

  spec <- tryCatch(
    mock_spec(
      spec_variables,
      spec_version = spec_version,
      provenance = provenance,
      model_hint = model_hint
    ),
    mockdata_problems = function(e) {
      e$message <- paste(c(conditionMessage(e), advice), collapse = "\n")
      stop(e)
    }
  )
  if (!is.null(problems)) {
    attr(spec, "skipped") <- list(problems = problems, total = nrow(variables))
  }
  spec
}

#' @noRd
# Formula and survival variables use other variables. Leave out those that need
# a skipped variable, then those that need them, until none are left.
.skip_dependents <- function(spec_variables, problems) {
  repeat {
    kept <- vapply(spec_variables, `[[`, character(1), "name")
    skipped <- setdiff(problems$where, kept)
    needs <- lapply(spec_variables, function(variable) intersect(variable$depends_on, skipped))
    affected <- lengths(needs) > 0
    if (!any(affected)) {
      return(list(variables = spec_variables, problems = problems))
    }
    reasons <- vapply(needs[affected], function(names) {
      paste0(
        "needs ", paste0("'", names, "'", collapse = ", "),
        if (length(names) == 1) ", which was skipped." else ", which were skipped."
      )
    }, character(1))
    problems <- rbind(problems, .problem("dependency_skipped", kept[affected], reasons))
    spec_variables <- spec_variables[!affected]
  }
}
