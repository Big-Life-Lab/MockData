# ==============================================================================
# Metadata-driven survival dates (#40) — spec-side helpers.
# Generation lives in generate_survival_dates() (same file, added in Task 3).
# ADR: development/adr/v05-survival-dates.md
# ==============================================================================

.survival_distributions <- c("uniform", "exponential", "gompertz")

#' @noRd
.is_survival_variable <- function(variable) {
  identical(variable$type, "survival")
}

#' @noRd
.is_derived_variable <- function(variable) {
  # Derived types are computed after baseline generation from already-generated
  # columns, so both backends skip them (ADR v05-survival-dates D1, D7).
  .is_formula_variable(variable) || .is_survival_variable(variable)
}

#' @noRd
.survival_dependencies <- function(variable) {
  if (!.is_survival_variable(variable)) {
    return(character(0))
  }
  deps <- as.character(c(variable$anchor, variable$censored_by))
  unique(deps[!is.na(deps) & nzchar(trimws(deps))])
}

#' @noRd
.validate_survival_variable <- function(variable) {
  errors <- character(0)
  label <- paste0("Survival variable '", variable$name, "'")
  is_number <- function(x) {
    is.numeric(x) && length(x) == 1 && !is.na(x) && is.finite(x)
  }

  if (.is_blank(variable$anchor)) {
    errors <- c(errors, paste0(
      label, " requires an anchor (the name of its entry-date variable)."
    ))
  }

  if (!.is_blank(variable$risk)) {
    errors <- c(errors, .validate_survival_risk(variable, label, is_number))
  } else {
    followup_min <- variable$followup_min
    followup_max <- variable$followup_max
    if (!is_number(followup_min) || !is_number(followup_max)) {
      errors <- c(errors, paste0(
        label, " requires finite numeric followup_min and followup_max (days)."
      ))
    } else {
      if (followup_min < 0) {
        errors <- c(errors, paste0(label, " followup_min must be >= 0."))
      }
      if (followup_min > followup_max) {
        errors <- c(errors, paste0(label, " followup_min must be <= followup_max."))
      }
    }

    event_prop <- variable$event_prop
    if (!is_number(event_prop) || event_prop < 0 || event_prop > 1) {
      errors <- c(errors, paste0(label, " event_prop must be a number in [0, 1]."))
    }

    distribution <- variable$distribution %||% "uniform"
    if (!distribution %in% .survival_distributions) {
      errors <- c(errors, paste0(
        label, " distribution must be one of: ",
        paste(.survival_distributions, collapse = ", "), "."
      ))
    }

    unused <- c("risk_period", "rate_ratio")
    unused <- unused[!vapply(variable[unused], is.null, logical(1))]
    if (length(unused) > 0) {
      errors <- c(errors, paste0(
        label, " has ", paste(unused, collapse = " and "), " but no risk column."
      ))
    }
  }

  end_date <- variable$end_date
  if (!is.null(end_date) &&
      !(inherits(end_date, "Date") && length(end_date) == 1 && !is.na(end_date))) {
    errors <- c(errors, paste0(label, " end_date must be one Date."))
  }

  for (param in c("shape", "rate")) {
    value <- variable[[param]]
    supplied <- !is.null(value) && !(length(value) == 1 && is.na(value))
    if (supplied && !(is_number(value) && value > 0)) {
      errors <- c(errors, paste0(
        label, " ", param, " must be a positive number when supplied."
      ))
    }
  }

  if (!identical(variable$rtype, "date")) {
    errors <- c(errors, paste0(label, " must have rType 'date'."))
  }
  if (!identical(variable$source_format %||% "analysis", "analysis")) {
    errors <- c(errors, paste0(
      label, " supports sourceFormat 'analysis' only in this version."
    ))
  }

  errors
}

#' @noRd
# Rules for a variable whose dates come from each person's risk (#73).
.validate_survival_risk <- function(variable, label, is_number) {
  errors <- character(0)
  is_name <- function(x) is.character(x) && length(x) == 1 && !.is_blank(x)
  if (!is_name(variable$risk)) {
    errors <- c(errors, paste0(label, " risk must be the name of one column."))
  }
  period <- variable$risk_period
  if (!is_number(period) || period < 1 || period != floor(period)) {
    errors <- c(errors, paste0(
      label, " requires risk_period, the number of days that the risk covers, as a ",
      "whole number of 1 or more. Five years is 1826 days."
    ))
  }
  if (!is.null(variable$rate_ratio) && !is_name(variable$rate_ratio)) {
    errors <- c(errors, paste0(label, " rate_ratio must be the name of one column."))
  }
  window <- c("followup_min", "followup_max", "event_prop", "shape", "rate")
  window <- window[!vapply(variable[window], is.null, logical(1))]
  if (!identical(variable$distribution %||% "uniform", "uniform")) {
    window <- c(window, "distribution")
  }
  if (length(window) > 0) {
    errors <- c(errors, paste0(
      label, " has a risk column, so ", paste(window, collapse = ", "),
      " cannot be used. The risk sets who has an event and when."
    ))
  }
  errors
}

#' @noRd
.validate_survival_referents <- function(spec) {
  errors <- character(0)
  for (variable in spec$variables) {
    if (!.is_survival_variable(variable)) next
    label <- paste0("Survival variable '", variable$name, "'")

    anchor <- variable$anchor
    if (!.is_blank(anchor)) {
      anchor_variable <- spec$variables[[anchor]]
      if (is.null(anchor_variable)) {
        errors <- c(errors, dependency_unknown = paste0(
          label, " has anchor '", anchor, "', which is not a variable in the ",
          "spec. Enable the entry-date variable or correct the anchor."
        ))
      } else if (!identical(anchor_variable$type, "date")) {
        errors <- c(errors, paste0(
          label, " has anchor '", anchor, "' of type '", anchor_variable$type,
          "'; an anchor must be a date variable."
        ))
      }
    }

    censor <- variable$censored_by
    if (.is_blank(censor)) next
    censor_variable <- spec$variables[[censor]]
    if (identical(censor, variable$name)) {
      errors <- c(errors, paste0(label, " cannot be censored by itself."))
    } else if (is.null(censor_variable)) {
      errors <- c(errors, dependency_unknown = paste0(
        label, " has censored_by '", censor,
        "', which is not a variable in the spec."
      ))
    } else if (!.is_survival_variable(censor_variable)) {
      errors <- c(errors, paste0(
        label, " has censored_by '", censor, "'; censored_by '", censor,
        "' must be a survival variable."
      ))
    } else if (!identical(censor_variable$anchor, anchor)) {
      errors <- c(errors, paste0(
        label, " has censored_by '", censor,
        "', which must share its anchor ('", anchor, "')."
      ))
    } else if (!.is_blank(censor_variable$censored_by)) {
      # ADR D7: with a chain (A by B, B by C) the sequential rules report A as
      # observed after observation ended, so chains are rejected in v0.5.
      errors <- c(errors, paste0(
        label, " has censored_by '", censor, "', which is itself censored by '",
        censor_variable$censored_by, "'. Chained censoring is not supported in ",
        "this version; censor '", variable$name, "' by the earliest date ",
        "directly, or derive observed outcomes after generation."
      ))
    }
  }
  errors
}

#' @noRd
.order_survival_variables <- function(spec) {
  survival_names <- names(spec$variables)[
    vapply(spec$variables, .is_survival_variable, logical(1))
  ]
  dependencies <- lapply(spec$variables[survival_names], .survival_dependencies)
  .order_dependent_variables(survival_names, dependencies, "Survival")
}

#' @noRd
.survival_param <- function(value, default) {
  if (is.null(value) || length(value) != 1 || is.na(value)) default else value
}

#' @noRd
.survival_event_days <- function(variable, n_events) {
  # Exact port of the legacy follow-up-time draws (R/create_date_var.R:305-340,
  # ADR v05-survival-dates D4), including behaviour filed as #54 (Gompertz
  # clamp) and #56 (exponential rate derived from the window, not `rate`).
  followup_min <- variable$followup_min
  followup_max <- variable$followup_max
  distribution <- tolower(variable$distribution %||% "uniform")

  if (distribution == "gompertz") {
    shape <- .survival_param(variable$shape, 0.1)
    rate <- .survival_param(variable$rate, 0.0001)
    u <- stats::runif(n_events)
    days <- (1 / shape) * log(1 - (shape / rate) * log(1 - u))
    return(pmax(followup_min, pmin(followup_max, days)))
  }
  if (distribution == "exponential") {
    rate_exp <- 1 / ((followup_max - followup_min) / 3)
    days <- stats::rexp(n_events, rate = rate_exp) + followup_min
    return(pmin(days, followup_max))
  }
  stats::runif(n_events, min = followup_min, max = followup_max)
}

#' @noRd
.draw_survival_dates <- function(variable, anchor_dates) {
  n <- length(anchor_dates)
  values <- rep(as.Date(NA), n)
  if (n == 0) {
    return(values)
  }
  # Legacy event assignment: a fixed count, shuffled (R/create_date_var.R:295).
  n_events <- floor(n * variable$event_prop)
  is_event <- c(rep(TRUE, n_events), rep(FALSE, n - n_events))
  is_event <- is_event[sample(n)]
  if (n_events > 0) {
    # floor(): legacy output is whole days because create_date_var() converts
    # dates to character and back (R/create_date_var.R:479).
    values[is_event] <- anchor_dates[is_event] +
      floor(.survival_event_days(variable, n_events))
  }
  values
}

#' @noRd
# A numeric column that a survival variable reads. `usable` is a test of each
# value and `rule` describes it. Messages give the number of rows, never a value.
.survival_column <- function(data, column, name, usable, rule) {
  label <- paste0("Survival variable '", name, "' uses column '", column, "'")
  values <- data[[column]]
  if (is.null(values)) {
    stop(label, ", which is not in the data. Add it before generating dates.", call. = FALSE)
  }
  if (!is.numeric(values)) {
    stop(label, ", which must hold numbers.", call. = FALSE)
  }
  rows <- function(n) paste(n, if (n == 1) "row" else "rows")
  absent <- sum(is.na(values))
  if (absent > 0) {
    stop(label, ", but ", rows(absent), " of it ", if (absent == 1) "is" else "are",
      " missing.", call. = FALSE)
  }
  wrong <- sum(!usable(values))
  if (wrong > 0) {
    stop(label, ", but ", rows(wrong), " of it ", if (wrong == 1) "is" else "are",
      " not ", rule, ".", call. = FALSE)
  }
  values
}

#' @noRd
# Dates with a constant rate for each person, set so that the chance of an event
# within `risk_period` days equals their risk (#73). Times are rounded down to whole
# days, so the day of the anchor is day 0 and an event is within the period when its
# day is below `risk_period`. This is exact only for a whole number of days.
.draw_risk_dates <- function(variable, data) {
  anchor_dates <- data[[variable$anchor]]
  risk <- .survival_column(data, variable$risk, variable$name,
    function(x) x >= 0 & x < 1, "at least 0 and below 1")
  rate <- -log1p(-risk) / variable$risk_period
  if (!.is_blank(variable$rate_ratio)) {
    rate <- rate * .survival_column(data, variable$rate_ratio, variable$name,
      function(x) x > 0 & is.finite(x), "above 0")
  }
  # One draw for each person, so changing one risk does not move other dates.
  days <- floor(stats::rexp(length(rate)) / rate)
  # At a risk of zero the rate is zero and the time is infinite.
  days[!is.finite(days)] <- NA
  anchor_dates + days
}

#' Generate survival dates from their anchor dates
#'
#' Computes each `type = "survival"` variable in `spec` from its anchor column
#' in `data`. Dates come either from a window or from a risk for each person; see
#' [mock_spec_survival()]. Times are in whole days, rounded down. Variables are
#' processed in dependency order; each is drawn and then has its rules applied: a
#' date earlier than its anchor becomes `NA`, a date after `end_date` becomes
#' `NA`, and, if `censored_by` is set, a date later than the censoring date
#' becomes `NA`. Draws use the isolated `survival` sub-stream of the seed
#' contract.
#'
#' Survival dates describe true values. [postprocess_mock_data()] applies
#' missing codes and garbage afterwards, independently for each column.
#'
#' @param data Data frame of generated baseline values (from
#'   [generate_mock_data_native()] or [generate_mock_data_simstudy()]),
#'   containing each anchor column as class `Date`, and any column that a
#'   variable names in `risk` or `rate_ratio`.
#' @param spec A `mock_spec`. Strict-validated at entry.
#' @param seed Optional whole-number seed. The caller's RNG state and kind are
#'   restored on exit.
#'
#' @return `data` with one appended `Date` column per survival variable.
#'   Returns `data` unchanged if the spec has no survival variables.
#' @family mock generation APIs
#' @seealso [mock_spec_survival()], [evaluate_mock_formulas()],
#'   [postprocess_mock_data()]
#'
#' @examples
#' spec <- mock_spec(
#'   mock_spec_date("entry", range = as.Date(c("2001-01-01", "2005-12-31"))),
#'   mock_spec_survival("death", anchor = "entry",
#'     followup_min = 365, followup_max = 7300, event_prop = 0.2)
#' )
#' baseline <- generate_mock_data_native(spec, n = 10, seed = 1)
#' generate_survival_dates(baseline, spec, seed = 1)
#'
#' @export
generate_survival_dates <- function(data, spec, seed = NULL) {
  if (!is.data.frame(data)) {
    stop("data must be a data frame.", call. = FALSE)
  }
  validate_mock_spec(spec, n = nrow(data), strict = TRUE)

  ordered <- .order_survival_variables(spec)
  if (length(ordered) == 0) {
    return(data)
  }

  anchors <- unique(vapply(spec$variables[ordered], function(variable) {
    variable$anchor
  }, character(1)))
  missing_anchors <- setdiff(anchors, names(data))
  if (length(missing_anchors) > 0) {
    stop(
      "data is missing anchor column(s) required by survival variables: ",
      paste(missing_anchors, collapse = ", "),
      call. = FALSE
    )
  }
  for (anchor in anchors) {
    if (!inherits(data[[anchor]], "Date")) {
      stop(
        "Anchor column '", anchor, "' must be of class Date; got ",
        class(data[[anchor]])[1], ". Convert it with as.Date() first.",
        call. = FALSE
      )
    }
  }

  .with_mock_seed(seed, stage = "survival", {
    for (name in ordered) {
      variable <- spec$variables[[name]]
      anchor_dates <- data[[variable$anchor]]
      values <- if (.is_blank(variable$risk)) {
        .draw_survival_dates(variable, anchor_dates)
      } else {
        .draw_risk_dates(variable, data)
      }
      # Legacy rules (R/create_wide_survival_data.R:347,363), applied per
      # variable in dependency order so a censoring date is already final.
      values[!is.na(values) & !is.na(anchor_dates) & values < anchor_dates] <-
        as.Date(NA)
      if (!is.null(variable$end_date)) {
        values[!is.na(values) & values > variable$end_date] <- as.Date(NA)
      }
      if (!.is_blank(variable$censored_by)) {
        censor <- data[[variable$censored_by]]
        values[!is.na(values) & !is.na(censor) & censor < values] <- as.Date(NA)
      }
      data[[name]] <- values
    }
    data
  })
}
