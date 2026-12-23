# ==============================================================================
# Problem records
# ==============================================================================
# One problem is one row: how serious it is, a fixed identifier for its kind,
# where it is, what is wrong, the likely cause and what to do. Error text is
# built from these rows, and the rows travel with the error, so callers need not
# parse messages (#72).
#
# `problem` leaves out the variable name, so that variables with the same
# problem can be counted and reported together.
#
# Records may quote worksheet cells. They must never quote a value from a
# person's row of data.
# ==============================================================================

# The kinds of problem. Code may depend on these names, so do not rename one:
# change the wording of its messages instead. The help page is built from this
# list, and a test checks that it matches the code.
.problem_ids <- c(
  range_unreadable = "No range can be read from `recStart`.",
  range_missing = "The worksheet has no row that could hold a range.",
  category_range_empty = "A range of categories holds no valid codes.",
  levels_missing = "A categorical variable has no valid categories.",
  missing_code_unlistable = "A range of missing codes cannot be listed as separate codes.",
  missing_code_rounded = "Decimal missing codes on an integer variable would be rounded.",
  number_unreadable = "A cell that should hold a number does not.",
  type_unsupported = "The variable type is missing, not supported, or does not suit the codes.",
  setting_invalid = "Another setting is not valid, such as a proportion.",
  anchor_missing = "A survival date has no `anchor`.",
  dependency_skipped = "The variable needs another variable that was skipped.",
  dependency_unknown = "The variable needs another variable that does not exist.",
  dependency_cycle = "Variables need each other, so none can be calculated first.",
  dependency_blocked = "The variable needs others that need each other.",
  formula_failed = "A formula could not be calculated.",
  formula_warning = "R gave a warning while a formula was calculated.",
  source_name_missing = "`variableStart` does not name a source variable.",
  source_values_conflict = "Variables share a source but have no values in common.",
  source_values_unread = "A variable cannot read some values of the source it shares.",
  source_rows_unreached = "A shared source never holds some values that the variable lists.",
  proportions_adjusted = "Proportions did not add to 1 and were adjusted.",
  formula_conflict = "The worksheet rows give different formulas.",
  distribution_unreadable = "The distribution could not be read, so uniform was used.",
  factor_converted = "A formula gave a factor, which was converted to its codes.",
  range_rarely_reached = "Few values of the distribution fall inside the range.",
  derived_left_out = "A derived variable was left for recodeflow to calculate.",
  source_shared = "The variable shares a source, so it has no column of its own.",
  legacy_generator = "The legacy generator was used.",
  other = "Any problem without an identifier of its own."
)

#' @noRd
# The list above as a list for the help page.
.problem_id_items <- function() {
  paste0("- `", names(.problem_ids), "`: ", .problem_ids, collapse = "\n")
}

#' @noRd
.problem <- function(id, where, problem, cause = NA_character_,
                     action = NA_character_, level = "error") {
  data.frame(
    level = level, id = id, where = where, problem = problem, cause = cause,
    action = action, stringsAsFactors = FALSE
  )
}

#' @noRd
# Conditions that carry a record, for .with_problem_log() to collect. Outside a
# run, they behave like any other error, warning or message.
.problem_condition <- function(record, type, text = .format_problems(record)) {
  structure(
    class = c("mockdata_problem", type, "condition"),
    list(message = text, call = NULL, problem = record)
  )
}

#' @noRd
.stop_problem <- function(id, where, problem, cause = NA_character_, action = NA_character_) {
  stop(.problem_condition(.problem(id, where, problem, cause, action), "error"))
}

#' @noRd
.warn_problem <- function(id, where, problem, cause = NA_character_, action = NA_character_) {
  warning(.problem_condition(.problem(id, where, problem, cause, action, "warning"), "warning"))
}

#' @noRd
# Record something the user should know that is not a fault. `text` is printed
# as a message; with show = FALSE it is only recorded.
.inform_problem <- function(id, where, problem, text, show = TRUE) {
  condition <- .problem_condition(
    .problem(id, where, problem, level = "info"), "message", paste0(text, "\n")
  )
  if (show) message(condition) else signalCondition(condition)
  invisible(NULL)
}

#' @noRd
# "Variable 'age' has no range." becomes "has no range." Text that names the
# variable in another way is left alone.
.without_variable_name <- function(text, where) {
  prefix <- paste0("Variable '", where, "' ")
  ifelse(startsWith(text, prefix), substring(text, nchar(prefix) + 1), text)
}

#' @noRd
# The record for any error or warning. `where` is the variable being worked on.
# If it is not known, the name is taken from text such as "Variable 'age' ...".
# Text that does not name a known variable is marked as a failure of it. `id` is
# for conditions that have no record.
.as_problem <- function(condition, where = NULL, id = "other") {
  if (inherits(condition, "mockdata_problem")) {
    return(condition$problem)
  }
  level <- if (inherits(condition, "warning")) "warning" else "error"
  text <- conditionMessage(condition)
  if (is.null(where)) {
    pattern <- "^[^']*[Vv]ariable '([^']+)'.*$"
    if (!grepl(pattern, text)) {
      return(.problem(id, NA_character_, text, level = level))
    }
    where <- sub(pattern, "\\1", text)
  }
  if (!grepl(paste0("'", where, "'"), text, fixed = TRUE)) {
    text <- paste0("failed: ", text)
  }
  .problem(id, where, .without_variable_name(text, where), level = level)
}

#' @noRd
# One line of text per distinct problem, in the order first met.
.format_problems <- function(problems) {
  text <- apply(problems[c("problem", "cause", "action")], 1, function(parts) {
    paste(parts[!is.na(parts)], collapse = " ")
  })
  vapply(unique(text), function(line) {
    names <- unique(problems$where[text == line & !is.na(problems$where)])
    quoted <- paste0("'", names, "'", recycle0 = TRUE)
    if (length(names) > 1) {
      return(paste0(
        length(names), " variables (", paste(quoted, collapse = ", "), "): ", line
      ))
    }
    if (length(names) == 0 || grepl(quoted, line, fixed = TRUE)) {
      return(line)
    }
    paste0("Variable ", quoted, " ", line)
  }, character(1), USE.NAMES = FALSE)
}

#' @noRd
# The text of an error or warning about several problems. R cuts a printed
# error or warning at getOption("warning.length") bytes, so longer text is also
# printed as a message, which R does not cut.
.report_problems <- function(problems, header = NULL, advice = NULL) {
  lines <- .format_problems(problems)
  compose <- function(note = "") {
    if (is.null(header)) {
      return(paste(c(lines, advice), collapse = "\n"))
    }
    paste(c(paste0(header, note, ":"), paste("-", lines), advice), collapse = "\n")
  }
  text <- compose()
  if (nchar(text, "bytes") >= getOption("warning.length", 1000L)) {
    message(text)
    text <- compose(" (full list printed above)")
  }
  text
}

#' @noRd
# A condition of class mockdata_problems, which carries several records.
.problems_condition <- function(problems, type, text) {
  structure(
    class = c("mockdata_problems", type, "condition"),
    list(message = text, call = NULL, problems = problems)
  )
}

#' @noRd
# Add records to the log of the run without telling the user yet, so that they
# are not lost if the run stops before it can report them.
.record_problems <- function(problems) {
  signalCondition(structure(
    class = c("mockdata_records", "condition"),
    list(message = "", call = NULL, problems = problems)
  ))
  invisible(problems)
}

#' @noRd
# Stop once for all the problems found among `total` variables.
.stop_for_problems <- function(problems, total, advice = NULL) {
  header <- if (nrow(problems) > 1) {
    paste0(length(unique(problems$where)), " of ", total, " variables cannot be generated")
  }
  stop(.problems_condition(problems, "error", .report_problems(problems, header, advice)))
}

#' @noRd
# Warn once about the variables that the user asked to skip. The records keep
# the level "error", because these variables are absent from the data.
.warn_skipped <- function(problems, total) {
  count <- length(unique(problems$where))
  header <- paste0(
    count, " of ", total, if (count == 1) {
      " variables was skipped because it cannot be generated"
    } else {
      " variables were skipped because they cannot be generated"
    }
  )
  warning(.problems_condition(problems, "warning", .report_problems(problems, header)))
}

#' @noRd
# Run `expr` and collect the records of every problem on the way. Warnings are
# held back and given once at the end, grouped. An error keeps its message and
# carries every record of the run. `finish` is called with "completed" or
# "stopped", the records, and the data (NULL if stopped). It returns NULL, or
# the text of a warning to give. A run is completed only once its warnings have
# been given, because the user can turn a warning into an error.
.with_problem_log <- function(expr, finish = function(status, problems, data) NULL) {
  problems <- NULL
  grouped <- list() # warnings about several problems, ready to give
  # A record can arrive twice: when it is found and when it is reported.
  add <- function(records) problems <<- unique(rbind(problems, records))
  close <- function(status, data = NULL) {
    note <- finish(status, problems, data)
    if (!is.null(note)) warning(note, call. = FALSE)
  }
  give_warnings <- function() {
    for (condition in grouped) warning(condition)
    held <- problems[problems$level == "warning", , drop = FALSE]
    if (NROW(held) > 0) {
      header <- if (length(.format_problems(held)) > 1) "Problems found while generating mock data"
      warning(.problems_condition(held, "warning", .report_problems(held, header)))
    }
  }
  with_records <- function(e) {
    e$problems <- problems
    class(e) <- unique(c("mockdata_problems", class(e)))
    e
  }
  # With options(warn = 2), a warning becomes an error. It must not replace the
  # error that stopped the run, so its text is printed as a message.
  close_stopped <- function() {
    withCallingHandlers(
      tryCatch({
        close("stopped")
        give_warnings()
      }, error = function(e) message(conditionMessage(e))),
      warning = function(w) {
        if (getOption("warn") >= 2) {
          message(conditionMessage(w))
          invokeRestart("muffleWarning")
        }
      }
    )
  }

  # These handlers listen without unwinding, so an error keeps its traceback.
  data <- withCallingHandlers(
    expr,
    mockdata_records = function(r) add(r$problems),
    warning = function(w) {
      if (inherits(w, "mockdata_problems")) {
        add(w$problems)
        grouped[[length(grouped) + 1]] <<- w
      } else {
        add(.as_problem(w))
      }
      invokeRestart("muffleWarning")
    },
    message = function(m) {
      if (inherits(m, "mockdata_problem")) add(m$problem)
    },
    error = function(e) {
      add(if (inherits(e, "mockdata_problems")) e$problems else .as_problem(e))
      close_stopped()
      stop(with_records(e))
    }
  )
  attr(data, "mockdata_problems") <- problems

  # If a warning stops the run here, no data are returned.
  completed <- FALSE
  on.exit(if (!completed) finish("stopped", problems, NULL))
  withCallingHandlers(give_warnings(), error = function(e) stop(with_records(e)))
  completed <- TRUE
  # The run file can still fail here, and that warning may be an error.
  withCallingHandlers(close("completed", data), error = function(e) stop(with_records(e)))
  data
}

#' List the problems found while generating mock data
#'
#' `mock_data_problems()` returns one row for each problem that
#' [create_mock_data()] met, from the data it returned or from the error it
#' stopped with. An error carries every problem of the run and not only the one
#' that stopped it.
#'
#' @param x A data frame from [create_mock_data()], or an error caught with
#'   [tryCatch()].
#'
#' @return A data frame with one row per problem, and no rows if there were
#'   none. The columns are:
#'   \describe{
#'     \item{level}{`"error"` (the variable was not generated), `"warning"`
#'       (generated, but check it) or `"info"`.}
#'     \item{id}{A fixed name for the kind of problem, listed below. The other
#'       text may be reworded, so use `id` to count or select problems.}
#'     \item{where}{The variable, or `NA` if the problem is not about one.}
#'     \item{problem}{What is wrong.}
#'     \item{cause}{The likely cause, or `NA`.}
#'     \item{action}{What to do, or `NA`.}
#'   }
#'
#' @details
#' The records are stored as an attribute of the data frame. Subsetting and some
#' other operations drop attributes, so read the records first.
#'
#' @section Identifiers:
#' `r .problem_id_items()`
#'
#' @examples
#' variables <- data.frame(
#'   variable = c("age", "years"),
#'   variableType = "Continuous",
#'   rType = "double",
#'   role = "enabled"
#' )
#' details <- data.frame(
#'   variable = c("age", "years"),
#'   recStart = c("[18,85]", "copy"),
#'   recEnd = "copy"
#' )
#'
#' # "years" has no range, so the run stops.
#' stopped <- tryCatch(
#'   create_mock_data("cycle1", variables, details, n = 5),
#'   error = identity
#' )
#' problems <- mock_data_problems(stopped)
#' problems
#' table(problems$id)
#'
#' @family generators
#' @seealso [create_mock_data()]
#' @export
mock_data_problems <- function(x) {
  if (is.data.frame(x)) {
    problems <- attr(x, "mockdata_problems", exact = TRUE)
    return(problems %||% .problem("", "", "")[0, ])
  }
  if (inherits(x, "mockdata_problems")) {
    return(x$problems)
  }
  if (inherits(x, "error")) {
    return(.as_problem(x))
  }
  stop("x must be a data frame or an error.", call. = FALSE)
}
