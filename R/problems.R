# ==============================================================================
# Problem records
# ==============================================================================
# One problem is one row: how serious it is, where it is, what is wrong, the
# likely cause and what to do. Error text is built from these rows, and the
# rows travel with the error, so callers need not parse messages (#72).
#
# `problem` leaves out the variable name, so that variables with the same
# problem can be counted and reported together.
#
# Records may quote worksheet cells. They must never quote a value from a
# person's row of data.
# ==============================================================================

#' @noRd
.problem <- function(where, problem, cause = NA_character_, action = NA_character_,
                     level = "error") {
  data.frame(
    level = level, where = where, problem = problem, cause = cause,
    action = action, stringsAsFactors = FALSE
  )
}

#' @noRd
# Stop with a problem record attached, for .as_problem() to collect.
.stop_problem <- function(where, problem, cause = NA_character_, action = NA_character_) {
  record <- .problem(where, problem, cause, action)
  stop(structure(
    class = c("mockdata_problem", "error", "condition"),
    list(message = .format_problems(record), call = NULL, problem = record)
  ))
}

#' @noRd
# "Variable 'age' has no range." becomes "has no range." Text that names the
# variable in another way is left alone.
.without_variable_name <- function(text, where) {
  prefix <- paste0("Variable '", where, "' ")
  ifelse(startsWith(text, prefix), substring(text, nchar(prefix) + 1), text)
}

#' @noRd
# The record for any error raised while working on `where`. An error that does
# not name the variable (for example, one from base R) is marked as a failure.
.as_problem <- function(error, where) {
  if (inherits(error, "mockdata_problem")) {
    return(error$problem)
  }
  text <- conditionMessage(error)
  if (!grepl(paste0("'", where, "'"), text, fixed = TRUE)) {
    text <- paste0("failed: ", text)
  }
  .problem(where, .without_variable_name(text, where))
}

#' @noRd
# One line of text per distinct problem, in the order first met.
.format_problems <- function(problems) {
  text <- apply(problems[c("problem", "cause", "action")], 1, function(parts) {
    paste(parts[!is.na(parts)], collapse = " ")
  })
  quoted <- paste0("'", problems$where, "'")
  vapply(unique(text), function(line) {
    names <- unique(quoted[text == line])
    if (length(names) > 1) {
      return(paste0(
        length(names), " variables (", paste(names, collapse = ", "), "): ", line
      ))
    }
    if (grepl(names, line, fixed = TRUE)) line else paste0("Variable ", names, " ", line)
  }, character(1), USE.NAMES = FALSE)
}

#' @noRd
# Stop once for all the problems found among `total` variables. R cuts a
# printed error at getOption("warning.length") bytes, so a longer list is also
# printed as a message, which R does not cut.
.stop_for_problems <- function(problems, total, advice = NULL) {
  lines <- .format_problems(problems)
  compose <- function(note = "") {
    if (nrow(problems) == 1) {
      return(paste(c(lines, advice), collapse = "\n"))
    }
    header <- paste0(
      length(unique(problems$where)), " of ", total,
      " variables cannot be generated", note, ":"
    )
    paste(c(header, paste("-", lines), advice), collapse = "\n")
  }

  text <- compose()
  if (nchar(text, "bytes") >= getOption("warning.length", 1000L)) {
    message(text)
    text <- compose(" (full list printed above)")
  }
  stop(structure(
    class = c("mockdata_problems", "error", "condition"),
    list(message = text, call = NULL, problems = problems)
  ))
}
