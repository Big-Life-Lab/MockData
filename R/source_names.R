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
#' `variables` holds only the enabled rows for this database.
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

#' The recStart entries that recodeflow compares with source values
#' @noRd
.source_rows <- function(details) {
  rows <- trimws(as.character(details$recStart))
  unique(rows[!is.na(rows) & !rows %in% c("", "else", "copy", "N/A") &
    !grepl("^(DerivedVar|Func)::|^garbage_", rows, ignore.case = TRUE)])
}

#' Which `values` does each recStart entry read? One column per entry.
#' @noRd
.rows_reading <- function(values, rows) {
  numbers <- suppressWarnings(as.numeric(values))
  read <- vapply(rows, function(row) {
    range <- if (grepl("^[[(]", row)) parse_range_notation(row, range_type = "continuous")
    if (is.null(range) || inherits(range$min, "Date")) {
      code <- suppressWarnings(as.numeric(row))
      return(if (is.na(code)) values == row else !is.na(numbers) & numbers == code)
    }
    above <- if (range$min_inclusive) numbers >= range$min else numbers > range$min
    below <- if (range$max_inclusive) numbers <= range$max else numbers < range$max
    !is.na(numbers) & above & below
  }, logical(length(values)))
  matrix(read, nrow = length(values), ncol = length(rows))
}

#' The specification that each variable is generated from, or NULL
#'
#' Built again from the worksheets, because the legacy generator has none.
#' @noRd
.source_specs <- function(harmonized, variables, variable_details, database) {
  if (!"databaseStart" %in% names(variable_details)) {
    database <- NULL
  }
  specs <- lapply(harmonized, function(variable) {
    row <- variables[which(variables$variable == variable)[1], , drop = FALSE]
    details <- .filter_recodeflow_details(variable_details, variable, database)
    tryCatch(
      suppressWarnings(.recodeflow_to_spec_variable(row, details, database)),
      error = function(e) NULL
    )
  })
  stats::setNames(specs, harmonized)
}

#' Valid values that stand for everything one variable can generate
#'
#' The levels of a categorical variable. For a continuous one, the ends of its
#' range, and points on and between the limits (`breaks`) used by the variables
#' that share its source.
#' @noRd
.values_to_test <- function(spec, breaks) {
  if (identical(spec$type, "categorical")) {
    return(spec$levels[spec$proportions > 0])
  }
  if (!identical(spec$type, "continuous")) {
    return(character(0))
  }
  range <- spec$range
  points <- sort(unique(c(range, breaks[breaks > range[1] & breaks < range[2]])))
  between <- (head(points, -1) + points[-1]) / 2
  if (identical(spec$rtype, "integer")) between <- floor(between)
  as.character(unique(c(points, between)))
}

#' Choose which variable supplies the values of a source that several share
#'
#' Prefers the variable whose valid values reach the most rows of all the
#' variables that share the source, as a survey file holds every documented code.
#' Ties go to the one with the fewest values that the others cannot read, then
#' to the one whose missing codes reach the most rows, then to a continuous
#' variable, then to the first in variable_details. Uses the
#' specifications and not the generated values, so the choice does not depend on
#' the seed or on `n`.
#' @return A list: the chosen `variable`; `unread`, a named list of example
#'   values that each other variable cannot read; `apart`, the variables with no
#'   valid row that reads any of them; and `unreached`, a named list of the valid
#'   rows of each variable that read none of them.
#' @noRd
.choose_source_variable <- function(sharing, specs, variable_details, database) {
  if (!"databaseStart" %in% names(variable_details)) {
    database <- NULL
  }
  rows <- lapply(stats::setNames(sharing, sharing), function(variable) {
    details <- .filter_recodeflow_details(variable_details, variable, database)
    # recEnd is optional. Without it, no row is a missing code.
    is_missing <- startsWith(as.character(details$recEnd %||% rep("", nrow(details))), "NA::") %in% TRUE
    list(
      valid = .source_rows(details[!is_missing, , drop = FALSE]),
      missing = .source_rows(details[is_missing, , drop = FALSE])
    )
  })
  breaks <- unlist(lapply(unlist(lapply(rows, `[[`, "valid")), function(row) {
    range <- parse_range_notation(row)
    if (is.numeric(range$min)) c(range$min, range$max)
  }))
  reach <- function(values, kind) {
    kinds <- Filter(length, lapply(rows, `[[`, kind))
    if (length(values) == 0 || length(kinds) == 0) {
      return(0)
    }
    mean(vapply(kinds, function(entries) {
      mean(colSums(.rows_reading(values, entries)) > 0)
    }, numeric(1)))
  }

  candidates <- lapply(sharing, function(variable) {
    spec <- specs[[variable]]
    values <- .values_to_test(spec, breaks)
    others <- Filter(function(row) length(row$valid) > 0, rows[setdiff(sharing, variable)])
    unread <- lapply(others, function(other) {
      values[rowSums(.rows_reading(values, c(other$valid, other$missing))) == 0]
    })
    share <- if (length(values) > 0) lengths(unread) / length(values) else numeric(0)
    unreached <- if (length(values) > 0) {
      lapply(rows, function(row) row$valid[colSums(.rows_reading(values, row$valid)) == 0])
    }
    list(
      reached = reach(values, "valid"),
      unread_share = if (length(share) > 0) mean(share) else 0,
      missing = reach(spec$missing_codes[spec$missing_proportions > 0], "missing"),
      continuous = identical(spec$type, "continuous"),
      unread = unread[lengths(unread) > 0],
      unreached = unreached[lengths(unreached) > 0],
      apart = names(share)[vapply(names(share), function(name) {
        length(unreached[[name]]) == length(rows[[name]]$valid)
      }, logical(1))]
    )
  })

  value <- function(name) vapply(candidates, function(candidate) as.numeric(candidate[[name]]), numeric(1))
  best <- order(
    -round(value("reached"), 6), round(value("unread_share"), 6),
    -round(value("missing"), 6), -value("continuous"),
    match(sharing, variable_details$variable)
  )[1]
  c(list(variable = sharing[best]), candidates[[best]][c("unread", "unreached", "apart")])
}

#' What recodeflow does with a source value that no row reads
#' @noRd
.unread_outcome <- function(variable, variable_details, database) {
  if (!"databaseStart" %in% names(variable_details)) {
    database <- NULL
  }
  details <- .filter_recodeflow_details(variable_details, variable, database)
  if ("else" %in% trimws(details$recStart)) {
    return("recodeflow will use its 'else' row")
  }
  "it has no 'else' row, so it will be missing (NA) after recoding"
}

#' Source columns hold numbers, as survey files do
#'
#' recodeflow reads a factor by the position of its levels, so the code 9 in the
#' levels 1, 2, 6, 9 would be read as 4. The type comes from every code allowed
#' by the specification, so that it does not depend on which were drawn.
#' @noRd
.source_values <- function(column, variable, spec) {
  drawn <- as.character(column)
  if (!is.factor(column) && !is.character(column)) {
    return(column)
  }
  if (any(grepl("^[[(].*[,;].*[])]$", drawn))) {
    stop(
      "Variable '", variable, "' holds the text of a range, such as '",
      grep("^[[(].*[,;].*[])]$", drawn, value = TRUE)[1], "', which is not a source ",
      "value. The legacy generator does this. Use validate = TRUE, or ",
      "column_names = \"harmonized\".",
      call. = FALSE
    )
  }
  allowed <- c(drawn, levels(column), spec$levels, spec$missing_codes)
  allowed <- allowed[!is.na(allowed)]
  if (anyNA(suppressWarnings(as.numeric(allowed)))) drawn else as.numeric(drawn)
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
  # The same rows as were used to generate the data.
  if ("role" %in% names(variables)) {
    variables <- variables[.role_matches(variables$role, "enabled", ignore.case = TRUE), , drop = FALSE]
  }
  if ("databaseStart" %in% names(variables)) {
    variables <- .filter_recodeflow_by_database(variables, database, allow_empty = TRUE)
  }

  harmonized <- names(data)
  source <- vapply(harmonized, function(variable) {
    .source_name(.variable_start_cell(variable, variables, variable_details, database), database)
  }, character(1), USE.NAMES = FALSE)

  if (anyNA(source)) {
    .stop_problem(
      "source_name_missing", harmonized[is.na(source)],
      "has no source variable in variableStart.",
      action = paste0(
        "Add '", database, "::<name>' or a default '[<name>]' to variableStart, ",
        "or remove '", database, "' from databaseStart."
      )
    )
  }
  source[source == ""] <- harmonized[source == ""]

  specs <- .source_specs(harmonized, variables, variable_details, database)
  shared <- unique(source[duplicated(source)])
  choices <- lapply(shared, function(name) {
    .choose_source_variable(harmonized[source == name], specs, variable_details, database)
  })
  chosen <- vapply(choices, `[[`, character(1), "variable")
  dropped <- source %in% shared & !harmonized %in% chosen
  apart <- lapply(choices, `[[`, "apart")
  if (any(lengths(apart) > 0)) {
    pairs <- paste0(
      shared, " (", chosen, " and ", vapply(apart, paste, character(1), collapse = ", "), ")"
    )[lengths(apart) > 0]
    .stop_problem("source_values_conflict", NA_character_, paste0(
      "Some variables share a source variable, so one column must serve them all: ",
      paste(pairs, collapse = "; "),
      ". These have no values in common. Correct their recStart or variableStart entries."
    ))
  }
  if (length(shared) > 0) {
    others <- vapply(shared, function(name) {
      paste(harmonized[dropped & source == name], collapse = ", ")
    }, character(1))
    .inform_problem(
      "source_shared", harmonized[dropped],
      "shares its source variable with another variable, so it has no column of its own.",
      paste0(
        "Some variables share a source variable, so one column is returned for each source: ",
        paste0(shared, " (from ", chosen, "; also the source of ", others, ")", collapse = "; ")
      )
    )
  }
  for (i in seq_along(choices)) {
    unread <- choices[[i]]$unread
    for (variable in names(unread)) {
      .warn_problem(
        "source_values_unread", variable,
        paste0(
          "cannot read some values of its source '", shared[i], "', which come from '",
          chosen[i], "'; ", .unread_outcome(variable, variable_details, database), "."
        ),
        cause = paste0("They include ", paste(head(unread[[variable]], 3), collapse = ", "), ".")
      )
    }
  }

  for (i in seq_along(choices)) {
    unreached <- choices[[i]]$unreached
    for (variable in names(unreached)) {
      .warn_problem(
        "source_rows_unreached", variable,
        paste0("lists values that its source '", shared[i], "' never holds."),
        cause = paste0(
          "They are ", paste(unreached[[variable]], collapse = ", "),
          ". The source comes from '", chosen[i], "'."
        ),
        action = "Check that these definitions belong to the same survey cycle."
      )
    }
  }

  diagnostics <- attr(data, "mockdata_diagnostics", exact = TRUE)
  data <- data[!dropped]
  data[] <- Map(.source_values, data, names(data), specs[names(data)])
  names(data) <- source[!dropped]
  if (!is.null(diagnostics)) {
    kept_diagnostics <- diagnostics$variables[harmonized[!dropped]]
    diagnostics$variables <- stats::setNames(
      Map(function(entry, name) c(entry, list(harmonized_variable = name)),
          kept_diagnostics, harmonized[!dropped]),
      names(data)
    )
    attr(data, "mockdata_diagnostics") <- diagnostics
  }
  data
}
