# ==============================================================================
# MockData v0.4 Native Backend
# ==============================================================================
# Baseline native generation from mock_spec. Post-processing for missing codes,
# garbage, diagnostics, and richer rType handling lands in later milestones.
# ==============================================================================

# Named generation stages -> fixed L'Ecuyer-CMRG sub-stream indices. Indices
# are FROZEN: adding a future stage must not renumber baseline/postprocess, or
# seeded output for existing features would shift. correlate (#42) is reserved
# though unused; survival (#40) and within_group (#74) are appended, never
# inserted.
.MOCK_STAGES <- c(
  baseline    = 0L,
  postprocess = 1L,
  formula     = 2L,
  correlate   = 3L,
  survival    = 4L,
  within_group = 5L
)

#' @noRd
.with_mock_seed <- function(seed, expr, stage = "baseline") {
  if (!stage %in% names(.MOCK_STAGES)) {
    stop("Unknown generation stage: '", stage, "'.", call. = FALSE)
  }
  if (is.null(seed)) {
    return(force(expr))
  }

  if (!is.numeric(seed) || length(seed) != 1 || is.na(seed) || seed != floor(seed)) {
    stop("seed must be a single whole number.", call. = FALSE)
  }

  # Save the caller's RNG state AND kind so generation never perturbs them.
  old_kind <- RNGkind()
  had_seed <- exists(".Random.seed", envir = .GlobalEnv, inherits = FALSE)
  if (had_seed) {
    old_seed <- get(".Random.seed", envir = .GlobalEnv, inherits = FALSE)
  }
  on.exit({
    # Suppress: restoring the caller's own ambient RNGkind (e.g. sample.kind
    # = "Rounding" from RNGversion("3.5.0")) would otherwise re-fire the
    # "non-uniform 'Rounding' sampler used" warning on every seeded call -
    # the caller already chose that kind and was already warned about it once.
    suppressWarnings(
      RNGkind(kind = old_kind[1], normal.kind = old_kind[2], sample.kind = old_kind[3])
    )
    if (had_seed) {
      assign(".Random.seed", old_seed, envir = .GlobalEnv)
    } else if (exists(".Random.seed", envir = .GlobalEnv, inherits = FALSE)) {
      rm(".Random.seed", envir = .GlobalEnv)
    }
  }, add = TRUE)

  # One L'Ecuyer-CMRG stream from the public seed, advanced to this stage's
  # provably-independent sub-stream. Pinning the kind makes output independent
  # of the caller's ambient RNGkind().
  set.seed(seed, kind = "L'Ecuyer-CMRG", normal.kind = "Inversion", sample.kind = "Rejection")
  stream <- .Random.seed
  for (i in seq_len(.MOCK_STAGES[[stage]])) {
    stream <- parallel::nextRNGStream(stream)
  }
  assign(".Random.seed", stream, envir = .GlobalEnv)

  force(expr)
}

#' @noRd
.empty_native_data <- function(n) {
  data.frame(row.names = seq_len(n))
}

#' @noRd
.sample_indices <- function(n_levels, n, prob = NULL) {
  if (n == 0) {
    return(integer(0))
  }
  sample.int(n_levels, size = n, replace = TRUE, prob = prob)
}

#' @noRd
.native_formula_variables <- function(spec) {
  names(Filter(function(variable) {
    # type == "formula" variables are supported (#39): the native backend
    # skips them (see generate_mock_data_native()) and evaluate_mock_formulas()
    # computes them post-baseline. This check only guards a *stray* formula
    # field left on a variable of some OTHER type (e.g. an adapter mistake) -
    # that combination remains an unsupported/fallback trigger.
    if (.is_formula_variable(variable)) {
      return(FALSE)
    }
    formula <- variable$formula
    !is.null(formula) &&
      !(is.character(formula) && length(formula) == 1 && (is.na(formula) || trimws(formula) == ""))
  }, spec$variables))
}

#' @noRd
.check_native_backend_scope <- function(spec) {
  formula_variables <- .native_formula_variables(spec)
  if (length(formula_variables) > 0) {
    stop(
      "Formula evaluation is not yet implemented in the M4 native backend. ",
      "Formula variable(s): ",
      paste(formula_variables, collapse = ", "),
      ". Expected in a later formula/dependency milestone.",
      call. = FALSE
    )
  }

  invisible(TRUE)
}

#' @noRd
.native_truncated_normal <- function(n, mean, sd, range, variable_name) {
  if (n == 0) {
    return(numeric(0))
  }

  values <- rep(NA_real_, n)
  remaining <- seq_len(n)
  attempts <- 0
  max_attempts <- 100

  while (length(remaining) > 0 && attempts < max_attempts) {
    draws <- stats::rnorm(length(remaining), mean = mean, sd = sd)
    valid <- draws >= range[[1]] & draws <= range[[2]]
    values[remaining[valid]] <- draws[valid]
    remaining <- remaining[!valid]
    attempts <- attempts + 1
  }

  if (length(remaining) > 0) {
    # Pathological truncation windows can make rejection sampling impractical;
    # keep generation bounded and tell the caller the tail came from uniform.
    .warn_problem(
      "range_rarely_reached", variable_name,
      paste0(
        "could not fill all truncated-normal values by rejection sampling; ",
        "using uniform draws for the remaining values."
      ),
      cause = "Few values of this mean and sd fall inside the range."
    )
    values[remaining] <- stats::runif(length(remaining), range[[1]], range[[2]])
  }

  values
}

# Exact truncation via inverse-CDF (pexp/qexp): exponential's CDF is
# closed-form and invertible, so no rejection-sampling fallback is needed
# (contrast .native_truncated_normal above).
#' @noRd
.native_truncated_exponential <- function(n, rate, range, variable_name) {
  if (n == 0) {
    return(numeric(0))
  }

  lower <- range[[1]]
  upper <- range[[2]]
  p_lower <- stats::pexp(lower, rate = rate)
  p_upper <- stats::pexp(upper, rate = rate)
  if (!is.finite(p_lower) || !is.finite(p_upper) || p_upper <= p_lower) {
    stop(
      "Variable '", variable_name,
      "' exponential distribution has no probability mass inside range [",
      lower, ", ", upper, "].",
      call. = FALSE
    )
  }
  stats::qexp(stats::runif(n, p_lower, p_upper), rate = rate)
}

#' @noRd
.coerce_native_continuous <- function(values, rtype, variable_name) {
  if (rtype == "integer") {
    return(as.integer(round(values)))
  }
  if (rtype %in% c("double", "numeric")) {
    return(as.numeric(values))
  }

  stop(
    "Variable '", variable_name, "' has unsupported native continuous rType '",
    rtype, "'.",
    call. = FALSE
  )
}

#' @noRd
.coerce_native_categorical <- function(values, levels, rtype, variable_name) {
  if (rtype == "factor") {
    return(factor(values, levels = levels))
  }
  if (rtype == "character") {
    return(as.character(values))
  }
  if (rtype == "integer") {
    converted <- suppressWarnings(as.integer(values))
    if (any(is.na(converted) & !is.na(values))) {
      stop(
        "Variable '", variable_name,
        "' integer categorical generation requires integer-like levels.",
        call. = FALSE
      )
    }
    return(converted)
  }
  if (rtype %in% c("double", "numeric")) {
    converted <- suppressWarnings(as.numeric(values))
    if (any(is.na(converted) & !is.na(values))) {
      stop(
        "Variable '", variable_name,
        "' numeric categorical generation requires numeric-like levels.",
        call. = FALSE
      )
    }
    return(converted)
  }
  if (rtype == "logical") {
    if (!all(values %in% c("TRUE", "FALSE", "true", "false", "1", "0", TRUE, FALSE))) {
      stop(
        "Variable '", variable_name,
        "' logical categorical generation requires TRUE/FALSE or 1/0 levels.",
        call. = FALSE
      )
    }
    return(values %in% c("TRUE", "true", "1", TRUE))
  }

  stop(
    "Variable '", variable_name, "' has unsupported native categorical rType '",
    rtype, "'.",
    call. = FALSE
  )
}

#' @noRd
.coerce_native_date <- function(values, rtype, variable_name) {
  if (rtype == "date") {
    return(values)
  }
  if (rtype == "character") {
    return(as.character(values))
  }

  stop(
    "Variable '", variable_name, "' has unsupported native date rType '",
    rtype, "'.",
    call. = FALSE
  )
}

#' @noRd
.generate_native_continuous <- function(variable, n) {
  distribution <- tolower(variable$distribution %||% "uniform")

  if (distribution == "uniform") {
    values <- stats::runif(n, variable$range[[1]], variable$range[[2]])
  } else if (distribution == "normal") {
    values <- .native_truncated_normal(
      n,
      variable$mean,
      variable$sd,
      variable$range,
      variable$name
    )
  } else if (distribution == "exponential") {
    values <- .native_truncated_exponential(
      n,
      variable$rate,
      variable$range,
      variable$name
    )
  } else {
    stop(
      "Native backend does not yet support continuous distribution '",
      distribution, "' for variable '", variable$name, "'.",
      call. = FALSE
    )
  }

  .coerce_native_continuous(values, variable$rtype, variable$name)
}

#' @noRd
.generate_native_categorical <- function(variable, n) {
  levels <- as.character(variable$levels)
  prob <- variable$proportions
  if (is.null(prob)) {
    prob <- rep(1 / length(levels), length(levels))
  }

  values <- levels[.sample_indices(length(levels), n, prob)]
  .coerce_native_categorical(values, levels, variable$rtype, variable$name)
}

#' @noRd
.generate_native_date <- function(variable, n) {
  distribution <- tolower(variable$distribution %||% "uniform")
  if (distribution != "uniform") {
    stop(
      "Native backend does not yet support date distribution '",
      distribution, "' for variable '", variable$name, "'.",
      call. = FALSE
    )
  }

  if (n == 0) {
    values <- as.Date(character(0))
  } else {
    range_numeric <- as.integer(variable$range)
    # Sample day offsets numerically, then restore Date class; this avoids
    # locale-dependent date parsing during generation.
    offsets <- .sample_indices(
      range_numeric[[2]] - range_numeric[[1]] + 1,
      n
    ) - 1
    values <- as.Date(range_numeric[[1]] + offsets, origin = "1970-01-01")
  }

  .coerce_native_date(values, variable$rtype, variable$name)
}

#' @noRd
.generate_native_variable <- function(variable, n) {
  if (variable$type == "continuous") {
    return(.generate_native_continuous(variable, n))
  }
  if (variable$type == "categorical") {
    return(.generate_native_categorical(variable, n))
  }
  if (variable$type == "date") {
    return(.generate_native_date(variable, n))
  }

  stop(
    "Native backend does not support variable type '", variable$type,
    "' for variable '", variable$name, "'.",
    call. = FALSE
  )
}

#' Generate mock data with the native backend
#'
#' `generate_mock_data_native()` consumes a validated `mock_spec` and generates
#' baseline valid values using MockData's native R backend. This milestone does
#' not yet apply missing-code injection, garbage values, diagnostics, or
#' optional `simstudy` features.
#'
#' @details
#' The native backend is the default MIT-licensed baseline engine. It currently
#' supports uniform continuous variables, truncated-normal continuous variables,
#' truncated-exponential continuous variables, categorical variables, and
#' uniform calendar dates. Missing codes, garbage
#' values, and diagnostics are intentionally handled by [postprocess_mock_data()]
#' so that all backends share the same audit trail.
#'
#' `type = "formula"` variables are skipped by this backend — they carry no
#' distribution to sample from. They are computed post-baseline by
#' [evaluate_mock_formulas()], which evaluates each formula over this
#' function's output columns in dependency order. A spec containing only
#' formula variables still returns an `n`-row, zero-column data frame here (see
#' [evaluate_mock_formulas()] for how columns are appended afterwards). A
#' stray `formula` field on a variable of some other type remains an
#' unsupported/fallback trigger.
#'
#' @param spec A `mock_spec` object.
#' @param n Non-negative whole number of rows to generate.
#' @param seed Optional whole-number seed. Generation uses an isolated
#'   L'Ecuyer-CMRG sub-stream and restores the caller's RNG state and kind on
#'   exit, so output is reproducible for a given seed and package version
#'   without perturbing the caller's RNG.
#'
#' @return A data frame with `n` rows and one column per non-derived
#'   `mock_spec` variable (`type = "survival"` and `type = "formula"`
#'   variables are appended afterwards by [generate_survival_dates()] and
#'   [evaluate_mock_formulas()]).
#' @family mock generation APIs
#' @seealso [mock_spec()], [mock_continuous()], [mock_spec_from_recodeflow()],
#'   [postprocess_mock_data()], [generate_mock_data_simstudy()],
#'   [evaluate_mock_formulas()]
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
#' data <- generate_mock_data_native(spec, n = 10, seed = 1)
#' head(data)
#'
#' @export
generate_mock_data_native <- function(spec, n, seed = NULL) {
  validate_mock_spec(spec, n = n, strict = TRUE)
  .check_native_backend_scope(spec)

  .with_mock_seed(seed, {
    # Derived variables (type = "formula" or "survival") are computed
    # post-baseline by evaluate_mock_formulas() and generate_survival_dates(). Filtering them
    # out here (rather than in .generate_native_variable()) leaves this
    # branch's assembly of `columns` byte-identical to before #39 for any
    # spec with no formula variables (the common, zero-seeded-output-change
    # case) - and a formula-only spec still falls through to the same
    # .empty_native_data(n) path a variable-less spec would use.
    generated_variables <- spec$variables[
      !vapply(spec$variables, .is_derived_variable, logical(1))
    ]
    if (length(generated_variables) == 0) {
      .empty_native_data(n)
    } else {
      columns <- lapply(generated_variables, .generate_native_variable, n = n)
      names(columns) <- names(generated_variables)
      as.data.frame(columns, stringsAsFactors = FALSE, check.names = FALSE)
    }
  }, stage = "baseline")
}
