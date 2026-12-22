# ==============================================================================
# Source variable names
# ==============================================================================
# Reads recodeflow `variableStart` cells, so that generated columns can carry
# the names that recodeflow::rec_with_table() looks for (#67).
# ==============================================================================

#' Source variable named by one variableStart cell, for one database
#'
#' Follows recodeflow: an exact `database::name` entry wins, then the first
#' `[name]` entry. Returns "" when the cell is blank or combines several
#' variables (`DerivedVar::[A, B]` or `database::[A, B]`), and `NA` when it names
#' no source for this database.
#' @noRd
.source_name <- function(variable_start, database) {
  if (.is_blank(variable_start) || grepl("^\\s*DerivedVar::", variable_start)) {
    return("")
  }
  entries <- trimws(strsplit(variable_start, ",", fixed = TRUE)[[1]])
  prefix <- paste0(database, "::")
  specific <- entries[startsWith(entries, prefix)]
  if (length(specific) > 0) {
    name <- trimws(substring(specific[1], nchar(prefix) + 1))
    # The comma inside `database::[A, B]` leaves an opening bracket here.
    return(if (startsWith(name, "[")) "" else name)
  }
  default <- entries[grepl("^\\[.+\\]$", entries)]
  if (length(default) > 0) {
    return(trimws(substr(default[1], 2, nchar(default[1]) - 1)))
  }
  NA_character_
}

#' The variableStart cell for one variable: details first, then variables
#'
#' rec_with_table() reads the details sheet, so it wins if the sheets disagree.
#' @noRd
.variable_start_cell <- function(variable, variables, variable_details, database) {
  cells <- character(0)
  if (!is.null(variable_details) && "variableStart" %in% names(variable_details)) {
    # Select the variable first: matching databases on every row, for every
    # variable, took most of a minute on the cchsflow worksheets.
    rows <- which(variable_details$variable == variable)
    if ("databaseStart" %in% names(variable_details)) {
      rows <- rows[.database_start_matches(variable_details$databaseStart[rows], database, allow_empty = TRUE)]
    }
    cells <- as.character(variable_details$variableStart[rows])
  }
  if ("variableStart" %in% names(variables)) {
    cells <- c(cells, as.character(variables$variableStart[which(variables$variable == variable)]))
  }
  cells <- cells[!is.na(cells) & trimws(cells) != ""]
  if (length(cells) > 0) cells[1] else NA_character_
}

#' Rename generated columns from harmonized to source variables
#'
#' Runs after every generation stage, because formulas and survival anchors
#' refer to harmonized names.
#' @noRd
.use_source_names <- function(data, variables, variable_details, database) {
  if (!"variableStart" %in% c(names(variables), names(variable_details))) {
    stop(
      "column_names = \"source\" needs a 'variableStart' column in variables ",
      "or variable_details.",
      call. = FALSE
    )
  }

  harmonized <- names(data)
  source <- vapply(harmonized, function(variable) {
    .source_name(.variable_start_cell(variable, variables, variable_details, database), database)
  }, character(1), USE.NAMES = FALSE)

  if (anyNA(source)) {
    stop(
      "variableStart names no source variable for: ",
      paste(harmonized[is.na(source)], collapse = ", "),
      ". Add '", database, "::<name>' or a default '[<name>]' to variableStart, ",
      "or remove '", database, "' from databaseStart.",
      call. = FALSE
    )
  }
  source[source == ""] <- harmonized[source == ""]

  repeated <- duplicated(source)
  if (any(repeated)) {
    shared <- unique(source[repeated])
    kept <- harmonized[match(shared, source)]
    dropped <- vapply(shared, function(name) {
      paste(harmonized[repeated & source == name], collapse = ", ")
    }, character(1))
    .inform_problem(
      harmonized[repeated],
      "shares its source variable with another variable, so it has no column of its own.",
      paste0(
        "Some variables share a source variable, so one column is returned for each source: ",
        paste0(shared, " (from ", kept, "; also the source of ", dropped, ")", collapse = "; ")
      )
    )
  }

  diagnostics <- attr(data, "mockdata_diagnostics", exact = TRUE)
  data <- data[!repeated]
  names(data) <- source[!repeated]
  if (!is.null(diagnostics)) {
    kept_diagnostics <- diagnostics$variables[harmonized[!repeated]]
    diagnostics$variables <- stats::setNames(
      Map(function(entry, name) c(entry, list(harmonized_variable = name)),
          kept_diagnostics, harmonized[!repeated]),
      names(data)
    )
    attr(data, "mockdata_diagnostics") <- diagnostics
  }
  data
}
