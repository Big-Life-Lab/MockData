# ==============================================================================
# MockData v0.4 Specification Layer
# ==============================================================================
# Normalized internal representation for direct APIs, recodeflow adapters, and
# optional generation backends.
# ==============================================================================

.mock_spec_version <- "0.4.0"

.mock_spec_probability_tolerance <- 1e-8

.mock_spec_model_hints <- c(
  "auto",
  "native",
  "simstudy",
  "native-postprocess",
  "simstudy-or-native",
  "simstudy-advanced",
  "diagnostic-required"
)

#' Model hints for MockData specifications
#'
#' Model hints are lightweight backend guidance carried by `mock_spec` objects
#' and variables. They are not generation commands; generation backends may use
#' them to choose a sensible default path.
#'
#' Supported values:
#' \describe{
#'   \item{`auto`}{Let MockData choose the backend.}
#'   \item{`native`}{Prefer the native MockData backend.}
#'   \item{`simstudy`}{Prefer the optional `simstudy` backend.}
#'   \item{`native-postprocess`}{Generate baseline values natively, then rely
#'   on MockData post-processing such as date/source-format conversion.}
#'   \item{`simstudy-or-native`}{Either backend is expected to be suitable.}
#'   \item{`simstudy-advanced`}{Feature is expected to need advanced `simstudy`
#'   support, such as correlations or survival durations.}
#'   \item{`diagnostic-required`}{Generation/post-processing must preserve
#'   diagnostics needed to interpret the result.}
#' }
#'
#' @name mock_spec_model_hints
NULL

`%||%` <- function(x, y) {
  if (is.null(x)) y else x
}

#' @noRd
.is_non_empty_string <- function(x) {
  is.character(x) && length(x) == 1 && !is.na(x) && nzchar(trimws(x))
}

#' @noRd
.normalize_provenance <- function(provenance, source = NULL) {
  if (is.null(provenance)) {
    provenance <- list(adapter = "direct", source = source %||% "direct")
  } else if (!is.list(provenance)) {
    provenance <- list(adapter = as.character(provenance), source = source %||% as.character(provenance))
  }

  if (!.is_non_empty_string(provenance$adapter)) {
    stop("provenance$adapter must be a non-empty string.", call. = FALSE)
  }
  if (is.null(provenance$source) && !is.null(source)) {
    provenance$source <- source
  } else if (is.null(provenance$source)) {
    provenance$source <- provenance$adapter
  }
  if (!.is_non_empty_string(provenance$source)) {
    stop("provenance$source must be a non-empty string.", call. = FALSE)
  }

  c(
    list(adapter = provenance$adapter, source = provenance$source),
    provenance[setdiff(names(provenance), c("adapter", "source"))]
  )
}

#' @noRd
.validate_model_hint <- function(model_hint) {
  if (length(model_hint) != 1 || is.na(model_hint) || !model_hint %in% .mock_spec_model_hints) {
    stop(
      "model_hint must be one of: ",
      paste(.mock_spec_model_hints, collapse = ", "),
      call. = FALSE
    )
  }

  invisible(TRUE)
}

#' @noRd
.new_mock_spec_variable <- function(name,
                                    type,
                                    rtype,
                                    distribution = NULL,
                                    range = NULL,
                                    levels = NULL,
                                    proportions = NULL,
                                    formula = NULL,
                                    missing_codes = character(0),
                                    missing_proportions = numeric(0),
                                    garbage_rules = list(),
                                    source_format = NULL,
                                    depends_on = character(0),
                                    provenance = NULL,
                                    model_hint = "auto",
                                    ...) {
  if (!is.character(name) || length(name) != 1 || is.na(name) || trimws(name) == "") {
    stop("mock_spec variable name must be a non-empty string.", call. = FALSE)
  }
  if (!is.character(type) || length(type) != 1 || is.na(type) || trimws(type) == "") {
    stop("mock_spec variable type must be a non-empty string.", call. = FALSE)
  }

  if (!is.null(distribution)) {
    distribution <- tolower(distribution)
  }

  .validate_model_hint(model_hint)

  structure(
    c(
      list(
        name = name,
        type = tolower(type),
        rtype = tolower(rtype),
        distribution = distribution,
        range = range,
        levels = levels,
        proportions = proportions,
        formula = formula,
        missing_codes = missing_codes,
        missing_proportions = missing_proportions,
        garbage_rules = garbage_rules,
        source_format = source_format,
        depends_on = depends_on,
        provenance = .normalize_provenance(provenance),
        model_hint = model_hint
      ),
      list(...)
    ),
    class = c("mock_spec_variable", "list")
  )
}

#' @noRd
.as_mock_spec_variable_list <- function(...) {
  variables <- list(...)

  if (length(variables) == 1 && is.null(variables[[1]])) {
    return(list())
  }

  if (length(variables) == 1 && is.list(variables[[1]]) && !inherits(variables[[1]], "mock_spec_variable")) {
    variables <- variables[[1]]
  }

  if (length(variables) == 0) {
    return(list())
  }

  if (!all(vapply(variables, inherits, logical(1), what = "mock_spec_variable"))) {
    stop("mock_spec() inputs must be mock_spec_variable objects.", call. = FALSE)
  }

  names(variables) <- vapply(variables, `[[`, character(1), "name")
  variables
}

#' @noRd
.direct_api_provenance <- function(source, provenance = NULL) {
  provenance <- provenance %||% list(source = source)

  if (!is.list(provenance)) {
    provenance <- list(source = as.character(provenance))
  }
  provenance$adapter <- "direct"
  provenance$source <- provenance$source %||% source

  .normalize_provenance(provenance, source = source)
}

#' Create a MockData specification
#'
#' `mock_spec()` creates the normalized v0.4 specification object used by the
#' new architecture. Direct APIs and recodeflow adapters should both normalize
#' into this shape before validation and generation.
#'
#' @details
#' The v0.4 API is layered. The `mock_*()` helpers are the simple direct API for
#' one-variable specifications. The `mock_spec_*()` constructors create variable
#' specifications that can be composed with `mock_spec()`. Metadata adapters,
#' such as [mock_spec_from_recodeflow()], translate external metadata into the
#' same internal shape. Generation backends consume `mock_spec` objects rather
#' than re-reading user-facing metadata.
#'
#' @param ... `mock_spec_variable` objects, or a single list of them. `NULL`
#'   creates an empty specification.
#' @param spec_version Character version of the specification shape.
#' @param provenance List or character describing where the spec came from.
#' @param model_hint Character backend hint. One of the supported MockData model
#'   hints.
#' @param validate Logical. If `TRUE`, validate the constructed specification
#'   before returning it.
#'
#' @return S3 object of class `mock_spec`.
#' @family mock specification APIs
#' @seealso [mock_continuous()], [mock_categorical()], [mock_date()],
#'   [mock_spec_from_recodeflow()], [generate_mock_data_native()],
#'   [postprocess_mock_data()]
#'
#' @examples
#' spec <- mock_spec(
#'   mock_spec_continuous("age", range = c(18, 85), rtype = "integer"),
#'   mock_spec_categorical(
#'     "smoking",
#'     levels = c("never", "former", "current"),
#'     proportions = c(0.5, 0.3, 0.2)
#'   )
#' )
#' validate_mock_spec(spec)
#'
#' @export
mock_spec <- function(...,
                      spec_version = .mock_spec_version,
                      provenance = list(adapter = "direct", source = "direct"),
                      model_hint = "auto",
                      validate = TRUE) {
  .validate_model_hint(model_hint)

  spec <- structure(
    list(
      spec_version = spec_version,
      provenance = .normalize_provenance(provenance),
      model_hint = model_hint,
      variables = .as_mock_spec_variable_list(...)
    ),
    class = c("mock_spec", "list")
  )

  if (isTRUE(validate)) {
    validate_mock_spec(spec, strict = TRUE)
  }

  spec
}

#' Create a direct continuous mock-data specification
#'
#' `mock_continuous()` is the simple direct API for continuous variables. It
#' returns a validated `mock_spec`; it does not generate data. Generation
#' backends will consume this specification in a later v0.4 milestone.
#'
#' @details
#' Use `mock_continuous()` when specifying one variable directly in R code. Use
#' [mock_spec_continuous()] with [mock_spec()] when composing several variables
#' or when writing an adapter from another metadata source.
#'
#' @param name Variable name.
#' @param range Numeric vector of length two giving the inclusive valid range.
#' @param distribution Distribution name. Defaults to `"uniform"`.
#' @param mean,sd Optional distribution parameters. Required when
#'   `distribution = "normal"`.
#' @param rtype R output type. Defaults to `"double"`.
#' @param rate Rate parameter; required when `distribution = "exponential"`.
#' @param missing_codes Explicit missing-code values.
#' @param missing_proportions Missing-code probabilities aligned to
#'   `missing_codes`.
#' @param garbage_rules List of intentional invalid-value rules.
#' @param provenance Optional provenance metadata. Defaults to the direct API.
#' @param model_hint Backend hint.
#' @param spec_version Character version of the specification shape.
#'
#' @return A validated `mock_spec` object containing one continuous variable.
#' @family direct specification APIs
#' @seealso [mock_spec()], [mock_spec_continuous()]
#'
#' @examples
#' age_spec <- mock_continuous(
#'   "age",
#'   range = c(18, 85),
#'   distribution = "normal",
#'   mean = 50,
#'   sd = 12,
#'   rtype = "integer"
#' )
#' validate_mock_spec(age_spec)
#'
#' wait_spec <- mock_continuous(
#'   "wait",
#'   range = c(0, 100),
#'   distribution = "exponential",
#'   rate = 0.1
#' )
#' validate_mock_spec(wait_spec)
#'
#' @export
mock_continuous <- function(name,
                            range,
                            distribution = "uniform",
                            mean = NA_real_,
                            sd = NA_real_,
                            rtype = "double",
                            rate = NA_real_,
                            missing_codes = numeric(0),
                            missing_proportions = numeric(0),
                            garbage_rules = list(),
                            provenance = NULL,
                            model_hint = "auto",
                            spec_version = .mock_spec_version) {
  provenance <- .direct_api_provenance("mock_continuous", provenance)

  mock_spec(
    mock_spec_continuous(
      name = name,
      range = range,
      distribution = distribution,
      mean = mean,
      sd = sd,
      rate = rate,
      rtype = rtype,
      missing_codes = missing_codes,
      missing_proportions = missing_proportions,
      garbage_rules = garbage_rules,
      provenance = provenance,
      model_hint = model_hint
    ),
    spec_version = spec_version,
    provenance = provenance,
    model_hint = model_hint
  )
}

#' Create a direct categorical mock-data specification
#'
#' `mock_categorical()` is the simple direct API for categorical variables. It
#' returns a validated `mock_spec`; it does not generate data.
#'
#' @details
#' Use `mock_categorical()` when specifying one variable directly in R code. Use
#' [mock_spec_categorical()] with [mock_spec()] when composing several variables
#' or when writing an adapter from another metadata source.
#'
#' @param name Variable name.
#' @param levels Character vector of valid levels or codes.
#' @param proportions Optional probabilities aligned to `levels`.
#' @param rtype R output type. Defaults to `"factor"`.
#' @param missing_codes Explicit missing-code values.
#' @param missing_proportions Missing-code probabilities aligned to
#'   `missing_codes`.
#' @param garbage_rules List of intentional invalid-value rules.
#' @param provenance Optional provenance metadata. Defaults to the direct API.
#' @param model_hint Backend hint.
#' @param spec_version Character version of the specification shape.
#'
#' @return A validated `mock_spec` object containing one categorical variable.
#' @family direct specification APIs
#' @seealso [mock_spec()], [mock_spec_categorical()]
#'
#' @examples
#' smoking_spec <- mock_categorical(
#'   "smoking",
#'   levels = c("never", "former", "current"),
#'   proportions = c(0.5, 0.3, 0.2),
#'   rtype = "character"
#' )
#' validate_mock_spec(smoking_spec)
#'
#' @export
mock_categorical <- function(name,
                             levels,
                             proportions = NULL,
                             rtype = "factor",
                             missing_codes = character(0),
                             missing_proportions = numeric(0),
                             garbage_rules = list(),
                             provenance = NULL,
                             model_hint = "auto",
                             spec_version = .mock_spec_version) {
  provenance <- .direct_api_provenance("mock_categorical", provenance)

  mock_spec(
    mock_spec_categorical(
      name = name,
      levels = levels,
      proportions = proportions,
      rtype = rtype,
      missing_codes = missing_codes,
      missing_proportions = missing_proportions,
      garbage_rules = garbage_rules,
      provenance = provenance,
      model_hint = model_hint
    ),
    spec_version = spec_version,
    provenance = provenance,
    model_hint = model_hint
  )
}

#' Create a direct date mock-data specification
#'
#' `mock_date()` is the simple direct API for date variables. It returns a
#' validated `mock_spec`; it does not generate data.
#'
#' @details
#' Date variables default to `model_hint = "native-postprocess"` because MockData
#' owns calendar-date generation and source-format conversion. Optional
#' backends may still generate other variables in the same specification.
#'
#' @param name Variable name.
#' @param range Date vector of length two giving the inclusive valid date range.
#' @param rtype R output type. Defaults to `"date"`.
#' @param source_format Source-format hint. Defaults to `"analysis"`.
#' @param missing_codes Explicit missing-code values.
#' @param missing_proportions Missing-code probabilities aligned to
#'   `missing_codes`.
#' @param garbage_rules List of intentional invalid-value rules.
#' @param provenance Optional provenance metadata. Defaults to the direct API.
#' @param model_hint Backend hint.
#' @param spec_version Character version of the specification shape.
#'
#' @return A validated `mock_spec` object containing one date variable.
#' @family direct specification APIs
#' @seealso [mock_spec()], [mock_spec_date()]
#'
#' @examples
#' interview_date_spec <- mock_date(
#'   "interview_date",
#'   range = as.Date(c("2001-01-01", "2005-12-31"))
#' )
#' validate_mock_spec(interview_date_spec)
#'
#' @export
mock_date <- function(name,
                      range,
                      rtype = "date",
                      source_format = "analysis",
                      missing_codes = character(0),
                      missing_proportions = numeric(0),
                      garbage_rules = list(),
                      provenance = NULL,
                      model_hint = "native-postprocess",
                      spec_version = .mock_spec_version) {
  provenance <- .direct_api_provenance("mock_date", provenance)

  mock_spec(
    mock_spec_date(
      name = name,
      range = range,
      rtype = rtype,
      source_format = source_format,
      missing_codes = missing_codes,
      missing_proportions = missing_proportions,
      garbage_rules = garbage_rules,
      provenance = provenance,
      model_hint = model_hint
    ),
    spec_version = spec_version,
    provenance = provenance,
    model_hint = model_hint
  )
}

#' Create a direct formula-derived mock-data specification
#'
#' `mock_formula()` is the simple direct API for formula-derived variables. It
#' returns a validated `mock_spec`; it does not generate data. Formula
#' variables have no `range`/`levels`/`distribution` of their own — their
#' values come from evaluating `formula` over other variables in the same
#' specification once those have been generated; see
#' [evaluate_mock_formulas()].
#'
#' @details
#' Use `mock_formula()` when specifying one formula variable directly in R
#' code. Use [mock_spec_formula()] with [mock_spec()] when composing several
#' variables or when writing an adapter from another metadata source.
#'
#' @param name Variable name.
#' @param formula Character scalar. An algebraic expression over other
#'   variable names, e.g. `"weight / (height^2)"`.
#' @param rtype R output type for the computed column. Defaults to `"double"`.
#' @param missing_codes Explicit missing-code values.
#' @param missing_proportions Missing-code probabilities aligned to
#'   `missing_codes`.
#' @param garbage_rules List of intentional invalid-value rules.
#' @param provenance Optional provenance metadata. Defaults to the direct API.
#' @param model_hint Backend hint.
#' @param spec_version Character version of the specification shape.
#'
#' @return A validated `mock_spec` object containing one formula variable.
#' @family direct specification APIs
#' @seealso [mock_spec()], [mock_spec_formula()], [evaluate_mock_formulas()]
#'
#' @examples
#' bmi_spec <- mock_spec(
#'   mock_spec_continuous("height", range = c(1.4, 2.1)),
#'   mock_spec_continuous("weight", range = c(45, 150)),
#'   mock_spec_formula("bmi", formula = "weight / (height^2)")
#' )
#' validate_mock_spec(bmi_spec)
#'
#' @export
mock_formula <- function(name,
                         formula,
                         rtype = "double",
                         missing_codes = numeric(0),
                         missing_proportions = numeric(0),
                         garbage_rules = list(),
                         provenance = NULL,
                         model_hint = "auto",
                         spec_version = .mock_spec_version) {
  provenance <- .direct_api_provenance("mock_formula", provenance)

  mock_spec(
    mock_spec_formula(
      name = name,
      formula = formula,
      rtype = rtype,
      missing_codes = missing_codes,
      missing_proportions = missing_proportions,
      garbage_rules = garbage_rules,
      provenance = provenance,
      model_hint = model_hint
    ),
    spec_version = spec_version,
    provenance = provenance,
    model_hint = model_hint
  )
}

#' Create a continuous variable specification
#'
#' @param name Variable name.
#' @param range Numeric vector of length two giving the inclusive valid range.
#' @param distribution Distribution name. Defaults to `"uniform"`.
#' @param mean,sd Optional distribution parameters.
#' @param rtype R output type. Defaults to `"double"`.
#' @param rate Rate parameter; required when `distribution = "exponential"`.
#' @param missing_codes Explicit missing-code values.
#' @param missing_proportions Missing-code probabilities aligned to
#'   `missing_codes`.
#' @param garbage_rules List of intentional invalid-value rules.
#' @param provenance Provenance metadata.
#' @param model_hint Backend hint.
#'
#' @return A `mock_spec_variable` object.
#' @family mock specification APIs
#' @seealso [mock_spec()], [mock_continuous()]
#'
#' @examples
#' age <- mock_spec_continuous(
#'   "age",
#'   range = c(18, 85),
#'   distribution = "normal",
#'   mean = 50,
#'   sd = 12,
#'   rtype = "integer"
#' )
#'
#' wait_spec <- mock_spec_continuous(
#'   "wait",
#'   range = c(0, 100),
#'   distribution = "exponential",
#'   rate = 0.1
#' )
#'
#' @export
mock_spec_continuous <- function(name,
                                 range,
                                 distribution = "uniform",
                                 mean = NA_real_,
                                 sd = NA_real_,
                                 rtype = "double",
                                 rate = NA_real_,
                                 missing_codes = numeric(0),
                                 missing_proportions = numeric(0),
                                 garbage_rules = list(),
                                 provenance = "direct",
                                 model_hint = "auto") {
  .new_mock_spec_variable(
    name = name,
    type = "continuous",
    rtype = rtype,
    distribution = distribution,
    range = range,
    mean = mean,
    sd = sd,
    rate = rate,
    missing_codes = missing_codes,
    missing_proportions = missing_proportions,
    garbage_rules = garbage_rules,
    provenance = provenance,
    model_hint = model_hint
  )
}

#' Create a categorical variable specification
#'
#' @param name Variable name.
#' @param levels Character vector of valid levels or codes.
#' @param proportions Optional probabilities aligned to `levels`.
#' @param rtype R output type. Defaults to `"factor"`.
#' @param missing_codes Explicit missing-code values.
#' @param missing_proportions Missing-code probabilities aligned to
#'   `missing_codes`.
#' @param garbage_rules List of intentional invalid-value rules.
#' @param provenance Provenance metadata.
#' @param model_hint Backend hint.
#'
#' @return A `mock_spec_variable` object.
#' @family mock specification APIs
#' @seealso [mock_spec()], [mock_categorical()]
#'
#' @examples
#' smoking <- mock_spec_categorical(
#'   "smoking",
#'   levels = c("never", "former", "current"),
#'   proportions = c(0.5, 0.3, 0.2),
#'   rtype = "character"
#' )
#'
#' @export
mock_spec_categorical <- function(name,
                                  levels,
                                  proportions = NULL,
                                  rtype = "factor",
                                  missing_codes = character(0),
                                  missing_proportions = numeric(0),
                                  garbage_rules = list(),
                                  provenance = "direct",
                                  model_hint = "auto") {
  .new_mock_spec_variable(
    name = name,
    type = "categorical",
    rtype = rtype,
    distribution = "categorical",
    levels = levels,
    proportions = proportions,
    missing_codes = missing_codes,
    missing_proportions = missing_proportions,
    garbage_rules = garbage_rules,
    provenance = provenance,
    model_hint = model_hint
  )
}

#' Create a date variable specification
#'
#' @param name Variable name.
#' @param range Date vector of length two giving the inclusive valid date range.
#' @param rtype R output type. Defaults to `"date"`.
#' @param source_format Source-format hint. Defaults to `"analysis"`.
#' @param missing_codes Explicit missing-code values.
#' @param missing_proportions Missing-code probabilities aligned to
#'   `missing_codes`.
#' @param garbage_rules List of intentional invalid-value rules.
#' @param provenance Provenance metadata.
#' @param model_hint Backend hint.
#'
#' @return A `mock_spec_variable` object.
#' @family mock specification APIs
#' @seealso [mock_spec()], [mock_date()]
#'
#' @examples
#' interview_date <- mock_spec_date(
#'   "interview_date",
#'   range = as.Date(c("2001-01-01", "2005-12-31"))
#' )
#'
#' @export
mock_spec_date <- function(name,
                           range,
                           rtype = "date",
                           source_format = "analysis",
                           missing_codes = character(0),
                           missing_proportions = numeric(0),
                           garbage_rules = list(),
                           provenance = "direct",
                           model_hint = "native-postprocess") {
  .new_mock_spec_variable(
    name = name,
    type = "date",
    rtype = rtype,
    distribution = "uniform",
    range = range,
    source_format = source_format,
    missing_codes = missing_codes,
    missing_proportions = missing_proportions,
    garbage_rules = garbage_rules,
    provenance = provenance,
    model_hint = model_hint
  )
}

#' Create a formula-derived variable specification
#'
#' `mock_spec_formula()` describes a variable computed from other generated
#' variables by evaluating an algebraic expression (a `mockFormula`), rather
#' than sampled from a distribution. Evaluation happens in a restricted
#' environment exposing only the generated columns and a fixed allow-list of
#' base functions; see [evaluate_mock_formulas()].
#'
#' @param name Variable name.
#' @param formula Character scalar. An algebraic expression over other
#'   variable names, e.g. `"weight / (height^2)"`.
#' @param rtype R output type for the computed column. Defaults to `"double"`.
#' @param missing_codes,missing_proportions,garbage_rules,provenance,model_hint
#'   As for other variable specifications; applied by post-processing.
#'
#' @return A `mock_spec_variable` object of type `"formula"`.
#' @family mock specification APIs
#' @seealso [mock_formula()], [evaluate_mock_formulas()]
#' @export
mock_spec_formula <- function(name,
                              formula,
                              rtype = "double",
                              missing_codes = numeric(0),
                              missing_proportions = numeric(0),
                              garbage_rules = list(),
                              provenance = "direct",
                              model_hint = "auto") {
  variable <- .new_mock_spec_variable(
    name = name,
    type = "formula",
    rtype = rtype,
    formula = formula,
    missing_codes = missing_codes,
    missing_proportions = missing_proportions,
    garbage_rules = garbage_rules,
    provenance = provenance,
    model_hint = model_hint
  )
  # Parse failures are reported by validate_mock_spec(), not the constructor,
  # matching the sibling constructors' defer-all-validation contract.
  # depends_on is computed once here at construction time; it is not
  # re-synced if `formula` is mutated afterwards.
  variable$depends_on <- tryCatch(
    .formula_dependencies(variable),
    error = function(e) character(0)
  )
  variable
}

#' Create a survival date variable specification
#'
#' `mock_spec_survival()` describes a date generated relative to an anchor
#' (entry) date. Survival variables are computed after baseline generation by
#' [generate_survival_dates()], so the anchor must be another variable in the
#' same [mock_spec()].
#'
#' There are two ways to say who has an event and when:
#'
#' - **A window.** `floor(n * event_prop)` rows, chosen at random, receive a date
#'   within `[followup_min, followup_max]` days of the anchor. The rest are `NA`.
#'   No other variable is related to the event.
#' - **A risk for each person.** `risk` names a column of the data that holds each
#'   person's chance of an event within `risk_period` days. Time to the event has
#'   a constant rate, `-log(1 - risk) / risk_period`, so events can also fall after
#'   the period. The day of the anchor is day 0, so an event is within the period
#'   if `date - anchor < risk_period`. Use this when the risks come from a known
#'   model and you want to check that your code recovers it.
#'
#' @param name Variable name.
#' @param anchor Name of the date variable this date is generated relative to.
#' @param followup_min,followup_max Follow-up window in days after the anchor.
#'   Not used with `risk`.
#' @param event_prop Share of rows that receive an event, in `[0, 1]`. Not used
#'   with `risk`.
#' @param distribution Distribution of follow-up time within a window:
#'   `"uniform"`, `"exponential"`, or `"gompertz"`. Not used with `risk`.
#' @param censored_by Optional name of a competing survival variable with the
#'   same anchor. Where that date is earlier than this one, this one becomes
#'   `NA`.
#' @param shape,rate Optional Gompertz parameters (defaults 0.1 and 0.0001).
#'   The exponential distribution derives its rate from the follow-up window.
#' @param source_format Output format. Only `"analysis"` (R `Date`) is
#'   supported for survival dates.
#' @param missing_codes,missing_proportions,garbage_rules,provenance,model_hint
#'   As for other variable specifications; applied by post-processing after
#'   the survival rules.
#' @param risk Optional name of a column in the data passed to
#'   [generate_survival_dates()]. It holds each person's risk of the event within
#'   `risk_period`, from 0 up to but not including 1.
#' @param risk_period Length of the period that `risk` refers to, as a whole number
#'   of days. Five years is 1826 days.
#' @param rate_ratio Optional name of a column of positive numbers that multiply
#'   each person's rate. Use it to plant a known error, such as 1.3 in one group
#'   and 1 elsewhere, and check that your calibration report finds it.
#' @param end_date Optional `Date` when observation ends for everyone. Events after
#'   it become `NA`.
#'
#' @return A `mock_spec_variable` object of type `"survival"`.
#' @family mock specification APIs
#' @seealso [generate_survival_dates()], [mock_spec_date()]
#'
#' @examples
#' spec <- mock_spec(
#'   mock_spec_date("entry", range = as.Date(c("2001-01-01", "2005-12-31"))),
#'   mock_spec_survival("death", anchor = "entry",
#'     followup_min = 365, followup_max = 7300, event_prop = 0.2),
#'   mock_spec_survival("event", anchor = "entry",
#'     followup_min = 0, followup_max = 5475, event_prop = 0.3,
#'     censored_by = "death")
#' )
#' validate_mock_spec(spec)
#'
#' # Deaths that follow a known risk
#' people <- data.frame(
#'   interview = as.Date("2005-06-01"),
#'   risk_5y = rep(c(0.02, 0.20), each = 50)
#' )
#' known <- mock_spec(
#'   mock_spec_date("interview", range = as.Date(c("2005-01-01", "2005-12-31"))),
#'   mock_spec_survival("death", anchor = "interview",
#'     risk = "risk_5y", risk_period = 1826,
#'     end_date = as.Date("2017-12-31"))
#' )
#' head(generate_survival_dates(people, known, seed = 1))
#'
#' @export
mock_spec_survival <- function(name,
                               anchor,
                               followup_min = NULL,
                               followup_max = NULL,
                               event_prop = NULL,
                               distribution = "uniform",
                               censored_by = NULL,
                               shape = NULL,
                               rate = NULL,
                               source_format = "analysis",
                               missing_codes = character(0),
                               missing_proportions = numeric(0),
                               garbage_rules = list(),
                               provenance = "direct",
                               model_hint = "native-postprocess",
                               risk = NULL,
                               risk_period = NULL,
                               rate_ratio = NULL,
                               end_date = NULL) {
  variable <- .new_mock_spec_variable(
    name = name,
    type = "survival",
    rtype = "date",
    distribution = distribution,
    source_format = source_format,
    missing_codes = missing_codes,
    missing_proportions = missing_proportions,
    garbage_rules = garbage_rules,
    provenance = provenance,
    model_hint = model_hint,
    anchor = anchor,
    censored_by = censored_by,
    followup_min = followup_min,
    followup_max = followup_max,
    event_prop = event_prop,
    shape = shape,
    rate = rate,
    risk = risk,
    risk_period = risk_period,
    rate_ratio = rate_ratio,
    end_date = end_date
  )
  # Computed once at construction, as for mock_spec_formula(); anchor and
  # censored_by feed the shared dependency ordering (ADR D7).
  variable$depends_on <- .survival_dependencies(variable)
  variable
}

#' Check whether an object is a MockData specification
#'
#' @param x Object to check.
#'
#' @return Logical scalar.
#'
#' @examples
#' spec <- mock_spec()
#' is_mock_spec(spec)
#' is_mock_spec(list())
#'
#' @export
is_mock_spec <- function(x) {
  inherits(x, "mock_spec")
}

#' @noRd
.new_mock_spec_validation_result <- function(valid = TRUE,
                                             errors = character(0),
                                             warnings = character(0),
                                             info = character(0)) {
  structure(
    list(
      valid = valid,
      errors = errors,
      warnings = warnings,
      info = info
    ),
    class = c("mock_spec_validation_result", "list")
  )
}

#' @export
print.mock_spec_validation_result <- function(x, ...) {
  status <- if (isTRUE(x$valid)) "valid" else "invalid"
  cat("MockData mock_spec validation result: ", status, "\n", sep = "")

  if (length(x$errors) > 0) {
    cat("\nErrors:\n")
    for (i in seq_along(x$errors)) {
      cat(i, ". ", x$errors[[i]], "\n", sep = "")
    }
  }

  if (length(x$warnings) > 0) {
    cat("\nWarnings:\n")
    for (i in seq_along(x$warnings)) {
      cat(i, ". ", x$warnings[[i]], "\n", sep = "")
    }
  }

  if (length(x$info) > 0) {
    cat("\nInfo:\n")
    for (i in seq_along(x$info)) {
      cat(i, ". ", x$info[[i]], "\n", sep = "")
    }
  }

  invisible(x)
}

#' @noRd
.validate_probability_vector <- function(values, label, allow_null = FALSE) {
  errors <- character(0)

  if (is.null(values)) {
    if (allow_null) {
      return(errors)
    }
    return(paste0(label, " must not be NULL."))
  }

  if (!is.numeric(values)) {
    errors <- c(errors, paste0(label, " must be numeric."))
  } else {
    if (any(is.na(values))) {
      errors <- c(errors, paste0(label, " must not contain NA values."))
    }
    if (any(values < 0 | values > 1, na.rm = TRUE)) {
      errors <- c(errors, paste0(label, " must be between 0 and 1."))
    }
  }

  errors
}

#' @noRd
.validate_provenance <- function(provenance, label) {
  errors <- character(0)

  if (!is.list(provenance)) {
    return(paste0(label, " provenance must be a list."))
  }
  if (!.is_non_empty_string(provenance$adapter)) {
    errors <- c(errors, paste0(label, " provenance$adapter must be a non-empty string."))
  }
  if (!.is_non_empty_string(provenance$source)) {
    errors <- c(errors, paste0(label, " provenance$source must be a non-empty string."))
  }

  errors
}

#' @noRd
.validate_missing_spec <- function(variable) {
  errors <- character(0)

  if (length(variable$missing_codes) == 0 && length(variable$missing_proportions) == 0) {
    return(errors)
  }

  if (length(variable$missing_codes) != length(variable$missing_proportions)) {
    errors <- c(errors, paste0(
      "Variable '", variable$name,
      "' must have one missing proportion per missing code."
    ))
  }

  errors <- c(errors, .validate_probability_vector(
    variable$missing_proportions,
    paste0("Variable '", variable$name, "' missing_proportions"),
    allow_null = FALSE
  ))

  missing_sum <- sum(variable$missing_proportions, na.rm = TRUE)
  if (missing_sum > 1 + .mock_spec_probability_tolerance) {
    errors <- c(errors, paste0(
      "Variable '", variable$name,
      "' missing proportions must sum to <= 1."
    ))
  }

  errors
}

# The output types that the generators can return for each type of variable.
# Formula and survival variables have checks of their own.
.mock_spec_rtypes <- list(
  continuous = c("integer", "double", "numeric"),
  categorical = c("factor", "character", "integer", "double", "numeric", "logical"),
  date = c("date", "character")
)

#' @noRd
# An output type, or codes, that would stop the generator or be changed by it. It
# works on one variable at a time, so they are checked here for one error to list
# them all.
.validate_rtype <- function(variable) {
  allowed <- .mock_spec_rtypes[[variable$type]]
  label <- paste0("Variable '", variable$name, "' ")
  if (is.null(allowed)) {
    return(character(0))
  }
  if (!variable$rtype %in% allowed) {
    return(c(type_unsupported = paste0(
      label, "has rType '", variable$rtype, "', which a ", variable$type,
      " variable cannot use. Use one of: ", paste(allowed, collapse = ", "), "."
    )))
  }
  errors <- character(0)
  check <- function(codes, proportions, what, advice) {
    codes <- as.character(codes)
    # Only codes that can be drawn matter.
    if (length(proportions) == length(codes)) codes <- codes[!proportions %in% 0]
    unsuited <- codes[!.code_suits(codes, variable$rtype)]
    if (length(unsuited) > 0) {
      errors <<- c(errors, type_unsupported = paste0(
        label, "has ", what, " that do not suit its rType '", variable$rtype, "', such as '",
        unsuited[1], "'. ", advice
      ))
    }
  }
  if (variable$type == "categorical") {
    check(variable$levels, variable$proportions, "categories",
          "Use rType = \"factor\", or correct the categories.")
  }
  # An R missing value fits every type. The text "NA" is a code like any other.
  is_code <- !is.na(variable$missing_codes)
  missing_shares <- variable$missing_proportions
  if (length(missing_shares) == length(is_code)) missing_shares <- missing_shares[is_code]
  check(variable$missing_codes[is_code], missing_shares, "missing codes",
        "Correct the codes or the rType.")
  errors
}

#' @noRd
# Can each code be held in this output type without being changed or lost?
.code_suits <- function(codes, rtype) {
  if (rtype == "logical") {
    return(codes %in% c("TRUE", "FALSE", "true", "false", "1", "0"))
  }
  if (!rtype %in% c("integer", "double", "numeric")) {
    return(rep(TRUE, length(codes)))
  }
  numbers <- suppressWarnings(as.numeric(codes))
  suits <- is.finite(numbers)
  if (rtype == "integer") {
    suits <- suits & numbers == trunc(numbers) & abs(numbers) <= .Machine$integer.max
  }
  suits
}

#' @noRd
# The usual output type of each type of variable.
.usual_rtype <- function(type) {
  usual <- c(categorical = "factor", date = "date", survival = "date")
  if (type %in% names(usual)) usual[[type]] else "double"
}

#' @noRd
# The lowest and highest value inside a range, or NULL if it holds none. Whole
# numbers and dates leave out an open end by moving one step inside it.
.limits_inside <- function(parsed, whole) {
  limits <- as.numeric(c(parsed$min, parsed$max))
  closed <- c(parsed$min_inclusive %||% TRUE, parsed$max_inclusive %||% TRUE)
  if (whole) {
    limits <- c(
      if (closed[1]) ceiling(limits[1]) else floor(limits[1]) + 1,
      if (closed[2]) floor(limits[2]) else ceiling(limits[2]) - 1
    )
    closed <- TRUE
  }
  if (limits[1] > limits[2] || (limits[1] == limits[2] && !all(closed))) NULL else limits
}

#' @noRd
# Garbage settings that would stop post-processing, which works on one variable
# at a time. Checked here so that one error can list them all. A rule with no
# proportion, or a proportion of 0, is not used, so its range is not checked.
.validate_garbage_rules <- function(variable) {
  rules <- variable$garbage_rules
  label <- paste0("Variable '", variable$name, "' ")
  if (length(rules) == 0 || !is.list(rules) || is.null(names(rules)) || any(names(rules) == "")) {
    return(character(0)) # postprocess_mock_data() reports unnamed rules
  }

  errors <- unlist(lapply(names(rules), function(name) {
    proportion <- rules[[name]]$proportion
    range <- rules[[name]]$range
    if (is.null(proportion) || length(proportion) != 1 || is.na(proportion) ||
        identical(as.numeric(proportion), 0)) {
      return(NULL)
    }
    if (!is.numeric(proportion) || proportion < 0 || proportion > 1) {
      return(paste0(label, "garbage rule '", name, "' needs a proportion from 0 to 1."))
    }
    if (is.null(range) || is.na(range) || trimws(range) == "") {
      return(paste0(label, "garbage rule '", name, "' is missing a range."))
    }
    parsed <- parse_range_notation(range, expand_integers = FALSE)
    if (is.null(parsed$min) || is.null(parsed$max)) {
      return(paste0(
        label, "has a garbage range that cannot be read: '", range,
        "'. Write it as a range such as [60,99]."
      ))
    }
    limits <- as.numeric(c(parsed$min, parsed$max))
    if (!all(is.finite(limits)) || limits[1] > limits[2]) {
      return(paste0(
        label, "has a garbage range '", range,
        "' that needs a lower limit followed by a higher one, both finite."
      ))
    }
    is_date <- identical(parsed$type, "date")
    if (variable$type %in% c("date", "survival") && !is_date) {
      return(paste0(label, "is a date, but its garbage range '", range, "' is not in dates."))
    }
    if (variable$rtype %in% c("integer", "double", "numeric") && is_date) {
      return(paste0(label, "is a number, but its garbage range '", range, "' is in dates."))
    }
    whole <- .garbage_is_whole(variable)
    if (is.null(.limits_inside(parsed, whole || is_date))) {
      return(paste0(
        label, "has a garbage range '", range, "' with no ",
        if (is_date) "date" else if (whole) "whole number" else "value", " inside it."
      ))
    }
    NULL
  }))
  if (length(errors) > 0) {
    return(errors)
  }

  total <- sum(vapply(rules, function(rule) {
    proportion <- rule$proportion
    if (length(proportion) != 1 || is.na(proportion)) 0 else as.numeric(proportion)
  }, numeric(1)))
  if (total > 1 + .mock_spec_probability_tolerance) {
    return(paste0(label, "garbage proportions add up to more than 1 (", signif(total, 4), ")."))
  }
  character(0)
}

#' @noRd
.validate_range <- function(range, variable_name, expected_class = "numeric") {
  errors <- character(0)

  if (is.null(range) || length(range) != 2) {
    return(paste0("Variable '", variable_name, "' range must have length 2."))
  }

  if (expected_class == "Date") {
    if (!inherits(range, "Date")) {
      errors <- c(errors, paste0("Variable '", variable_name, "' range must be Date."))
    }
  } else if (!is.numeric(range)) {
    errors <- c(errors, paste0("Variable '", variable_name, "' range must be numeric."))
  }

  if (any(is.na(range))) {
    errors <- c(errors, paste0("Variable '", variable_name, "' range must not contain NA values."))
  } else if (range[[1]] > range[[2]]) {
    errors <- c(errors, paste0("Variable '", variable_name, "' range lower bound must be <= upper bound."))
  }

  errors
}

#' @noRd
# One record for each error text. Its name, if it has one, is the identifier.
.validation_problems <- function(errors, where = NULL) {
  ids <- names(errors) %||% rep("", length(errors))
  ids[ids == ""] <- "setting_invalid"
  do.call(rbind, Map(function(text, id) {
    if (is.null(where)) {
      return(.as_problem(simpleError(text), id = id))
    }
    .problem(id, where, .without_variable_name(text, where))
  }, unname(errors), ids))
}

#' @noRd
# Returns the text of each error, named with its identifier if it is not
# "setting_invalid".
.validate_mock_spec_variable <- function(variable) {
  errors <- character(0)

  if (!inherits(variable, "mock_spec_variable")) {
    return("All mock_spec variables must inherit from mock_spec_variable.")
  }

  # The checks below need one output type. If there is none, say so and carry on
  # with the usual one, so that other problems are still found.
  if (!.is_non_empty_string(variable$rtype)) {
    usual <- .usual_rtype(variable$type)
    errors <- c(errors, type_unsupported = paste0(
      "Variable '", variable$name, "' needs one rType, such as '", usual, "'."
    ))
    variable$rtype <- usual
  }

  errors <- c(errors, .validate_missing_spec(variable))
  errors <- c(errors, .validate_garbage_rules(variable))
  errors <- c(errors, .validate_rtype(variable))
  errors <- c(errors, .validate_provenance(
    variable$provenance,
    paste0("Variable '", variable$name, "'")
  ))
  if (is.null(variable$model_hint) ||
      length(variable$model_hint) != 1 ||
      is.na(variable$model_hint) ||
      !variable$model_hint %in% .mock_spec_model_hints) {
    errors <- c(errors, paste0(
      "Variable '", variable$name,
      "' model_hint must be one of: ",
      paste(.mock_spec_model_hints, collapse = ", "),
      "."
    ))
  }

  if (variable$type == "continuous") {
    errors <- c(errors, .validate_range(variable$range, variable$name, "numeric"))
    if (identical(variable$distribution, "normal")) {
      if (is.null(variable$mean) || length(variable$mean) != 1 || is.na(variable$mean)) {
        errors <- c(errors, paste0("Variable '", variable$name, "' normal distribution requires mean."))
      }
      if (is.null(variable$sd) || length(variable$sd) != 1 || is.na(variable$sd) || variable$sd <= 0) {
        errors <- c(errors, paste0("Variable '", variable$name, "' normal distribution requires sd > 0."))
      }
    }
    if (identical(variable$distribution, "exponential")) {
      if (is.null(variable$rate) || length(variable$rate) != 1 ||
          is.na(variable$rate) || variable$rate <= 0) {
        errors <- c(errors, paste0(
          "Variable '", variable$name,
          "' exponential distribution requires rate > 0."
        ))
      }
    }
  } else if (variable$type == "categorical") {
    if (is.null(variable$levels) || length(variable$levels) == 0) {
      errors <- c(errors, paste0("Variable '", variable$name, "' must have at least one level."))
    }
    if (!is.null(variable$proportions)) {
      if (length(variable$levels) != length(variable$proportions)) {
        errors <- c(errors, paste0("Variable '", variable$name, "' must have one proportion per level."))
      }
      errors <- c(errors, .validate_probability_vector(
        variable$proportions,
        paste0("Variable '", variable$name, "' proportions"),
        allow_null = FALSE
      ))
      prop_sum <- sum(variable$proportions, na.rm = TRUE)
      if (abs(prop_sum - 1) > .mock_spec_probability_tolerance) {
        errors <- c(errors, paste0("Variable '", variable$name, "' proportions must sum to 1."))
      }
    }
  } else if (variable$type == "date") {
    errors <- c(errors, .validate_range(variable$range, variable$name, "Date"))
  } else if (variable$type == "formula") {
    f <- variable$formula
    if (is.null(f) || !is.character(f) || length(f) != 1 || is.na(f) ||
        trimws(f) == "") {
      errors <- c(errors, paste0(
        "Variable '", variable$name,
        "' formula type requires a non-empty character formula."
      ))
    } else {
      parse_error <- tryCatch({ str2lang(f); NULL }, error = function(e) conditionMessage(e))
      if (!is.null(parse_error)) {
        errors <- c(errors, paste0(
          "Variable '", variable$name, "' formula could not be parsed: ", parse_error
        ))
      }
    }
    if (!variable$rtype %in% c("double", "numeric", "integer", "factor", "character", "logical")) {
      errors <- c(errors, paste0(
        "Variable '", variable$name, "' has unsupported formula rType '", variable$rtype, "'."
      ))
    }
  } else if (variable$type == "survival") {
    errors <- c(errors, .validate_survival_variable(variable))
  } else {
    errors <- c(errors, paste0("Variable '", variable$name, "' has unsupported type '", variable$type, "'."))
  }

  errors
}

#' Validate a MockData specification
#'
#' @param spec A `mock_spec` object.
#' @param n Optional number of rows expected for generation. If supplied, must
#'   be a non-negative whole number.
#' @param strict Logical. If `TRUE`, invalid specs throw an error. If `FALSE`,
#'   a validation result object is returned.
#'
#' @return A `mock_spec_validation_result` object when valid or `strict = FALSE`.
#'
#' @examples
#' spec <- mock_spec(mock_spec_continuous("age", range = c(18, 85)))
#' validate_mock_spec(spec)
#'
#' result <- validate_mock_spec(list(), strict = FALSE)
#' result$valid
#'
#' @export
validate_mock_spec <- function(spec, n = NULL, strict = TRUE) {
  errors <- character(0)
  warnings <- character(0)
  info <- character(0)
  order_problems <- NULL

  if (!is_mock_spec(spec)) {
    errors <- c(errors, "spec must be a mock_spec object.")
  } else {
    if (!.is_non_empty_string(spec$spec_version)) {
      errors <- c(errors, "mock_spec must have a non-empty scalar spec_version.")
    }
    errors <- c(errors, .validate_provenance(spec$provenance, "mock_spec"))
    if (is.null(spec$model_hint) ||
        length(spec$model_hint) != 1 ||
        is.na(spec$model_hint) ||
        !spec$model_hint %in% .mock_spec_model_hints) {
      errors <- c(errors, paste0(
        "mock_spec model_hint must be one of: ",
        paste(.mock_spec_model_hints, collapse = ", "),
        "."
      ))
    }
    if (is.null(spec$variables) || !is.list(spec$variables)) {
      errors <- c(errors, "mock_spec variables must be a list.")
    } else {
      variable_names <- names(spec$variables)
      if (length(variable_names) != length(unique(variable_names))) {
        errors <- c(errors, "mock_spec variable names must be unique.")
      }
      for (variable in spec$variables) {
        errors <- c(errors, .validate_mock_spec_variable(variable))
      }

      # Each of these stops with a record of its own. They run separately, so that
      # a problem found by one does not hide a problem in another.
      ordering <- function(expr) {
        tryCatch({
          expr
          character(0)
        }, error = function(e) {
          records <- if (inherits(e, "mockdata_problems")) e$problems else .as_problem(e)
          order_problems <<- rbind(order_problems, records)
          text <- if (inherits(e, "mockdata_problems")) .format_problems(records) else conditionMessage(e)
          stats::setNames(text, rep("recorded", length(text)))
        })
      }
      errors <- c(errors, ordering(.validate_formula_referents(spec)))
      errors <- c(errors, ordering(.order_formula_variables(spec)))

      errors <- c(errors, .validate_survival_referents(spec))
      errors <- c(errors, ordering(.order_survival_variables(spec)))
    }
  }

  if (!is.null(n)) {
    if (!is.numeric(n) || length(n) != 1 || is.na(n) || !is.finite(n) ||
        n < 0 || n != floor(n)) {
      errors <- c(errors, "n must be a non-negative whole number.")
    }
  }

  valid <- length(errors) == 0
  result <- .new_mock_spec_validation_result(valid, unname(errors), warnings, info)

  if (!valid && isTRUE(strict)) {
    recorded <- (names(errors) %||% rep("", length(errors))) == "recorded"
    stop(.problems_condition(
      rbind(.validation_problems(errors[!recorded]), order_problems),
      "error", paste(errors, collapse = "\n")
    ))
  }

  result
}
