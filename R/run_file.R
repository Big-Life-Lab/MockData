# ==============================================================================
# Run file
# ==============================================================================
# An optional record of one create_mock_data() run, in the "Key: value" format
# of a package's DESCRIPTION file. The first record describes the run; each
# later record is one problem. read.dcf(path, all = TRUE) reads it back.
# ==============================================================================

.run_file_first_field <- "MockData-run"

#' @noRd
.is_file_path <- function(x) {
  is.character(x) && length(x) == 1 && !is.na(x) && nzchar(x)
}

#' @noRd
# Is this a run file? The first line must be the format number, and the first
# record must have the other fields that every run file has.
.is_run_file <- function(path) {
  lines <- suppressWarnings(readLines(path, n = 50, warn = FALSE))
  if (!isTRUE(grepl(paste0("^", .run_file_first_field, ": [0-9]+$"), lines[1], useBytes = TRUE))) {
    return(FALSE)
  }
  first_record <- lines[cumsum(!nzchar(lines)) == 0]
  all(vapply(c("Status: ", "MockData-version: "), function(field) {
    any(startsWith(first_record, field))
  }, logical(1)))
}

#' @noRd
# Check the path before any work, so that a long run cannot fail at the end. An
# earlier run file may be replaced, but no other file.
.check_log_file <- function(log_file) {
  if (is.null(log_file)) {
    return(invisible(NULL))
  }
  if (!.is_file_path(log_file)) {
    stop("log_file must be NULL or a single file path.", call. = FALSE)
  }
  if (!dir.exists(dirname(log_file))) {
    stop("log_file cannot be written: its folder does not exist: ", dirname(log_file), call. = FALSE)
  }
  if (dir.exists(log_file)) {
    stop("log_file is a folder, not a file: ", log_file, call. = FALSE)
  }
  if (file.exists(log_file) && file.size(log_file) > 0 && !.is_run_file(log_file)) {
    stop(
      "log_file already exists and is not a MockData run file, so it was not ",
      "replaced: ", log_file,
      call. = FALSE
    )
  }
  invisible(NULL)
}

#' @noRd
# The file name (without its folder, which may name a person) and checksum of a
# worksheet. A data frame is written to a temporary CSV file to get a checksum.
.describe_worksheet <- function(x) {
  if (is.null(x)) {
    return(list(source = "none", md5 = NA_character_))
  }
  if (is.data.frame(x)) {
    path <- tempfile(fileext = ".csv")
    on.exit(unlink(path))
    # Some data frames, such as those with list columns, cannot be written.
    md5 <- tryCatch(
      {
        write.csv(x, path, row.names = FALSE)
        unname(tools::md5sum(path))
      },
      error = function(e) NA_character_
    )
    return(list(source = "data frame", md5 = md5))
  }
  if (!.is_file_path(x)) {
    return(list(source = "not readable", md5 = NA_character_))
  }
  list(source = basename(x), md5 = unname(suppressWarnings(tools::md5sum(x))))
}

#' @noRd
# Settings are recorded before they are checked, so that a stopped run has them.
# One that is not valid could hold anything, such as a column of data, so its
# value is not recorded.
.log_number <- function(x) {
  if (!is.numeric(x) || length(x) != 1 || !is.finite(x)) {
    return("not valid")
  }
  format(as.numeric(x), scientific = FALSE, trim = TRUE, digits = 15)
}

#' @noRd
.log_database <- function(x) {
  if (!is.character(x) || length(x) == 0 || anyNA(x)) {
    return("not valid")
  }
  if (length(x) > 1) {
    return(paste(length(x), "values"))
  }
  gsub("[[:space:]]+", " ", x)
}

#' @noRd
# Write the run file. The text of any failure is returned for the caller to give
# as a warning, so that logging cannot stop a run or hide why it stopped.
.try_run_file <- function(...) {
  tryCatch(
    {
      .write_run_file(...)
      NULL
    },
    error = function(e) paste0("The run file could not be written: ", conditionMessage(e))
  )
}

#' @noRd
# `run` is a named list of the settings to record; `worksheets` holds the
# variables and variable_details arguments as the user gave them.
.write_run_file <- function(log_file, run, worksheets, status, problems, data) {
  variables <- .describe_worksheet(worksheets$variables)
  details <- .describe_worksheet(worksheets$variable_details)
  count <- function(level) sum(problems$level == level)
  header <- c(
    list(1, Status = status),
    run,
    list(
      Finished = .utc_time(),
      `Variables-returned` = if (is.null(data)) 0 else ncol(data),
      `MockData-version` = as.character(utils::packageVersion("MockData")),
      `R-version` = as.character(getRversion()),
      `Variables-source` = variables$source,
      `Variables-md5` = variables$md5,
      `Details-source` = details$source,
      `Details-md5` = details$md5,
      Errors = count("error"),
      Warnings = count("warning"),
      Information = count("info"),
      Note = "May quote worksheet cells and file names. Review before sharing."
    )
  )
  names(header)[1] <- .run_file_first_field

  # An error about a file quotes its path. Keep the file name only.
  paths <- Filter(.is_file_path, worksheets)
  clean <- function(text) {
    for (path in paths) text <- gsub(path, basename(path), text, fixed = TRUE)
    gsub("[[:space:]]*\n[[:space:]]*", " ", text)
  }

  # Write a new file beside the old one and then swap them, so that a failure
  # part of the way leaves the old one as it was.
  partial <- tempfile(".mockdata-run-", tmpdir = dirname(log_file))
  on.exit(unlink(partial))
  connection <- suppressWarnings(tryCatch(
    file(partial, "w", encoding = "UTF-8"),
    error = function(e) stop("no file can be created in ", dirname(log_file), call. = FALSE)
  ))
  tryCatch(
    {
      .write_record(header, connection)
      for (i in seq_len(NROW(problems))) {
        record <- lapply(problems[i, ], clean)
        names(record) <- paste0(toupper(substring(names(record), 1, 1)), substring(names(record), 2))
        writeLines("", connection)
        .write_record(record, connection)
      }
    },
    finally = close(connection)
  )
  .check_log_file(log_file) # another program may have written there meanwhile
  if (!suppressWarnings(file.rename(partial, log_file))) {
    stop("the new file could not replace ", log_file, call. = FALSE)
  }
  invisible(NULL)
}

#' @noRd
.write_record <- function(record, connection) {
  values <- vapply(record, as.character, character(1))
  values <- t(values[!is.na(values)])
  write.dcf(values, connection, keep.white = colnames(values))
}

#' @noRd
.utc_time <- function() {
  format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
}
