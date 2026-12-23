# ==============================================================================
# Detailed values within a recorded group (#74)
# ==============================================================================
# Each person gets one uniform draw, which picks a value from the shares of their
# group. A person's value therefore does not depend on who else is in the data.
# ==============================================================================

#' @noRd
# A seed for one variable, made from the user's seed and the variable's name.
# Without it, two variables drawn with the same seed would use the same random
# numbers and be perfectly correlated. The multiplier is larger than any character
# code, so that short, similar names such as "Aa" and "BB" get different seeds, and
# small enough that every product is an exact whole number.
.seed_for <- function(seed, name) {
  if (is.null(seed) || !is.numeric(seed) || length(seed) != 1 || is.na(seed)) {
    return(seed)
  }
  Reduce(function(hash, code) (hash * 1664525 + code) %% 2147483647, utf8ToInt(name), seed %% 2147483647)
}

#' @noRd
.group_error <- function(code, ...) {
  stop("Group ", code, " ", ..., call. = FALSE)
}

#' @noRd
.require_columns <- function(table, columns, label) {
  absent <- setdiff(columns, names(table))
  if (!is.data.frame(table) || length(absent) > 0) {
    stop(label, " must be a data frame with columns ", paste(columns, collapse = ", "), ".",
      call. = FALSE)
  }
}

#' @noRd
# One row per value for the groups that only have a range.
.values_from_ranges <- function(ranges) {
  rows <- lapply(seq_len(nrow(ranges)), function(i) {
    code <- as.character(ranges$code[i])
    low <- ranges$low[i]
    high <- ranges$high[i]
    if (is.na(low) || is.na(high)) {
      .group_error(code, "has no ", if (is.na(low)) "lowest" else "highest",
        " value, so its values cannot be equally likely. Give weights for this group.")
    }
    if (low > high) .group_error(code, "is not in order: its lowest value is above its highest.")
    if (low != floor(low) || high != floor(high)) {
      .group_error(code, "must start and end at a whole number.")
    }
    data.frame(code = code, value = seq(low, high), weight = 1, stringsAsFactors = FALSE)
  })
  do.call(rbind, rows)
}

#' @noRd
.check_weights <- function(weights, ranges, by) {
  if (!is.numeric(weights$weight) || anyNA(weights$weight) ||
      any(weights$weight < 0 | !is.finite(weights$weight))) {
    stop("Every weight must be a number that is 0 or more.", call. = FALSE)
  }
  if (anyNA(weights[c("code", "value", by)])) {
    stop("weights has missing values in ", paste(c("code", "value", by), collapse = ", "), ".",
      call. = FALSE)
  }
  repeated <- duplicated(weights[c("code", "value", by)])
  if (any(repeated)) .group_error(weights$code[repeated][1], "lists a value more than once.")
  if (is.null(ranges)) return(invisible(NULL))
  limits <- ranges[match(weights$code, as.character(ranges$code)), ]
  has_range <- !is.na(limits$code)
  if (!is.numeric(weights$value) && any(has_range)) {
    .group_error(weights$code[has_range][1], "has a range, so its values in weights must be numbers.")
  }
  if (!is.numeric(weights$value)) return(invisible(NULL))
  outside <- (weights$value < limits$low) %in% TRUE | (weights$value > limits$high) %in% TRUE
  if (any(outside)) {
    .group_error(weights$code[outside][1], "has weights for values outside its range.")
  }
}

#' Draw a detailed value within the group recorded in existing data
#'
#' Public survey files often group a variable that the restricted file reports in
#' detail: age 32 becomes "30 to 34". `draw_within_group()` adds a detailed column
#' that agrees with each person's group, so that code written for the restricted
#' file can be tested. The new values are mock data. They add no information
#' about a person beyond their group.
#'
#' @param data Data frame that has the group column.
#' @param group Name of the group column.
#' @param name Name of the detailed column to add.
#' @param ranges Data frame with one row for each group and columns `code`, `low`
#'   and `high`: the lowest and highest whole number in the group. Every whole
#'   number in the range is equally likely, unless `weights` covers the group.
#'   Use `NA` for a group with no highest value; it then needs weights.
#' @param weights Optional data frame with columns `code`, `value` and `weight`,
#'   and one row for each value a group can take. Weights need not add to 1. Any
#'   other column must also be a column of `data`, such as sex, and the weights
#'   then apply to people with the same value of it. Values may be text for groups
#'   without a range, which lets one public category be split into several detailed
#'   ones.
#' @param missing_codes Optional named vector that gives the detailed code for
#'   each missing code in the group column, such as `c("96" = 996)`. `NA` always
#'   stays `NA`. Any other code without a range or weights is an error.
#' @param seed Optional whole-number seed. The caller's RNG state and kind are
#'   restored on exit. `name` is part of the seed, so variables drawn with the
#'   same seed are unrelated to each other.
#'
#' @return `data` with one more column, `name`.
#'
#' @details
#' Drawn values are related to other variables only through the group and the
#' weights. For example, a drawn time in Canada could be longer than a drawn age.
#' Check such rules after drawing.
#'
#' @family mock generation APIs
#'
#' @examples
#' people <- data.frame(age_group = c(6, 6, 16, 99), sex = c(1, 2, 1, 2))
#' ranges <- data.frame(code = c(6, 16), low = c(30, 80), high = c(34, NA))
#' older <- data.frame(code = 16, value = 80:95, weight = 16:1)
#' draw_within_group(people, "age_group", "age", ranges, weights = older,
#'   missing_codes = c("99" = 999), seed = 1)
#'
#' @export
draw_within_group <- function(data, group, name, ranges = NULL, weights = NULL,
                              missing_codes = NULL, seed = NULL) {
  if (!is.data.frame(data)) stop("data must be a data frame.", call. = FALSE)
  if (!group %in% names(data)) stop("Column '", group, "' is not in the data.", call. = FALSE)
  if (name %in% names(data)) stop("Column '", name, "' is already in the data.", call. = FALSE)
  if (is.null(ranges) && is.null(weights)) stop("Give ranges or weights.", call. = FALSE)

  if (!is.null(ranges)) {
    .require_columns(ranges, c("code", "low", "high"), "ranges")
    repeated <- duplicated(as.character(ranges$code))
    if (any(repeated)) .group_error(ranges$code[repeated][1], "has more than one row in ranges.")
  }
  by <- character(0)
  if (!is.null(weights)) {
    .require_columns(weights, c("code", "value", "weight"), "weights")
    by <- setdiff(names(weights), c("code", "value", "weight"))
    absent <- setdiff(by, names(data))
    if (length(absent) > 0) {
      stop("weights has column ", paste(absent, collapse = ", "), ", which is not in the data.",
        call. = FALSE)
    }
    if (is.factor(weights$value)) weights$value <- as.character(weights$value)
    if (!(is.character(weights$value) || is.numeric(weights$value))) {
      stop("The values in weights must be numbers or text.", call. = FALSE)
    }
    weights$code <- as.character(weights$code)
    .check_weights(weights, ranges, by)
  }

  codes <- as.character(data[[group]])
  weighted <- unique(weights$code)
  ranged <- setdiff(as.character(ranges$code), weighted)
  unknown <- setdiff(codes[!is.na(codes)], c(weighted, ranged, names(missing_codes)))
  if (length(unknown) > 0) {
    stop("Column '", group, "' has codes with no range or weights: ",
      paste(sort(unknown), collapse = ", "), ". Add them, or list them in missing_codes.",
      call. = FALSE)
  }

  # People who share a group, and any weighting variables, share a set of values.
  key <- function(table, rows, columns) {
    do.call(paste, c(lapply(table[rows, columns, drop = FALSE], as.character), sep = "\r"))
  }
  template <- if (is.null(weights)) numeric(0) else weights$value[0]
  if (length(ranged) > 0 && is.character(template)) {
    stop("Text values need weights for every group.", call. = FALSE)
  }
  values <- if (is.character(template)) rep(NA_character_, nrow(data)) else rep(NA_real_, nrow(data))
  in_range <- ranges[as.character(ranges$code) %in% intersect(ranged, codes), , drop = FALSE]
  sets <- list()
  if (!is.null(in_range) && nrow(in_range) > 0) {
    flat <- .values_from_ranges(in_range)
    sets <- split(flat[c("value", "weight")], flat$code)
  }
  position <- codes
  rows <- which(codes %in% weighted)
  if (length(rows) > 0) {
    position[rows] <- paste(codes[rows], if (length(by)) key(data, rows, by) else "", sep = "\r")
    label <- paste(weights$code, if (length(by)) key(weights, seq_len(nrow(weights)), by) else "",
      sep = "\r")
    without <- sum(!position[rows] %in% label)
    if (without > 0) {
      stop("weights does not cover ", without, if (without == 1) " row" else " rows",
        " of the data. Give weights for every combination of the group and ",
        paste(by, collapse = ", "), ".", call. = FALSE)
    }
    empty <- tapply(weights$weight, label, sum) == 0
    empty <- intersect(names(empty)[empty], position)
    if (length(empty) > 0) {
      .group_error(sub("\r.*$", "", empty[1]), "needs at least one weight above 0.")
    }
    sets <- c(sets, split(weights[c("value", "weight")], label))
  }

  uniform <- .with_mock_seed(.seed_for(seed, name), stats::runif(nrow(data)), stage = "within_group")
  for (one in intersect(unique(position), names(sets))) {
    set <- sets[[one]]
    set <- set[set$weight > 0, , drop = FALSE]
    members <- which(position == one)
    above <- cumsum(set$weight) / sum(set$weight)
    values[members] <- set$value[findInterval(uniform[members], above[-length(above)]) + 1]
  }
  if (!is.null(missing_codes)) {
    rows <- which(codes %in% names(missing_codes))
    values[rows] <- unname(missing_codes[codes[rows]])
  }
  data[[name]] <- values
  data
}
