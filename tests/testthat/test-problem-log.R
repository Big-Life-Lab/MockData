# Problem records for a whole run: grouped warnings, skipping, the accessor and
# the run file. See development/plans/2026-12-22-logging-proposal.md.

log_variables <- function(names, types = "Continuous", ...) {
  data.frame(
    variable = names, variableType = types,
    rType = ifelse(types == "Categorical", "factor", ifelse(types == "Date", "date", "double")),
    role = "enabled", databaseStart = "cycle1", ..., stringsAsFactors = FALSE
  )
}

log_details <- function(names, rec_start, rec_end = "copy", ...) {
  data.frame(
    variable = names, databaseStart = "cycle1", recStart = rec_start,
    recEnd = rec_end, ..., stringsAsFactors = FALSE
  )
}

read_log <- function(path) read.dcf(path, all = TRUE)

# "age" is fine; "years_a" has no range.
mixed_variables <- log_variables(c("age", "years_a"))
mixed_details <- log_details(c("age", "years_a"), c("[18,85]", "copy"))

# Two categorical variables whose proportions add to 0.8.
uneven_variables <- log_variables(c("sex", "smoke"), "Categorical")
uneven_details <- log_details(
  rep(c("sex", "smoke"), each = 2), c("1", "2", "1", "2"), c("1", "2", "1", "2"),
  proportion = 0.4
)

run <- function(variables, details, ...) {
  create_mock_data("cycle1", variables, details, n = 20, seed = 1, ...)
}

catch_warnings <- function(expr) {
  texts <- character(0)
  value <- withCallingHandlers(expr, warning = function(w) {
    texts <<- c(texts, conditionMessage(w))
    invokeRestart("muffleWarning")
  })
  list(value = value, warnings = texts)
}

ids_of <- function(x) {
  problems <- mock_data_problems(x)
  stats::setNames(problems$id, problems$where)
}

# ---- Grouped warnings --------------------------------------------------------

test_that("warnings are given once, at the end, with shared problems on one line", {
  result <- catch_warnings(run(uneven_variables, uneven_details))

  expect_length(result$warnings, 1)
  expect_match(result$warnings, "2 variables ('sex', 'smoke')", fixed = TRUE)
  expect_match(result$warnings, "sum to 0.8", fixed = TRUE)
})

test_that("warnings are still given when the run then stops", {
  variables <- rbind(uneven_variables, mixed_variables)
  details <- rbind(uneven_details, transform(mixed_details, proportion = NA))
  texts <- character(0)
  err <- tryCatch(
    withCallingHandlers(run(variables, details), warning = function(w) {
      texts <<- c(texts, conditionMessage(w))
      invokeRestart("muffleWarning")
    }),
    error = identity
  )

  expect_s3_class(err, "mockdata_problems")
  expect_length(texts, 1)
  expect_match(texts, "sum to 0.8", fixed = TRUE)
  expect_equal(mock_data_problems(err)$where, c("sex", "smoke", "years_a"))
  expect_equal(mock_data_problems(err)$level, c("warning", "warning", "error"))
})

test_that("a warning turned into an error does not replace the real error", {
  variables <- rbind(uneven_variables, mixed_variables)
  details <- rbind(uneven_details, transform(mixed_details, proportion = NA))
  old <- options(warn = 2)
  on.exit(options(old))
  expect_message(
    err <- tryCatch(run(variables, details), error = identity), "sum to 0.8", fixed = TRUE
  )

  expect_match(conditionMessage(err), "Variable 'years_a' has no parseable")
  expect_equal(mock_data_problems(err)$where, c("sex", "smoke", "years_a"))
})

test_that("an error without records of its own still carries the earlier ones", {
  # "z" needs "u", which is in no worksheet, so the run stops after the skip.
  variables <- log_variables(c("bad", "good", "z"))
  details <- log_details(
    c("bad", "good", "z"), c("copy", "[1,8]", "DerivedVar::[u]"),
    mockFormula = c(NA, NA, "u + 2")
  )
  path <- tempfile()
  err <- tryCatch(
    suppressWarnings(run(variables, details, on_problem = "skip", log_file = path)),
    error = identity
  )

  expect_s3_class(err, "error")
  expect_equal(mock_data_problems(err)$where[1], "bad")
  expect_equal(read_log(path)$Where[2], "bad")
  expect_gt(nrow(mock_data_problems(err)), 1)
})

test_that("a warning that stops a finished run is recorded as stopping it", {
  path <- tempfile()
  old <- options(warn = 2)
  on.exit(options(old))
  err <- tryCatch(run(uneven_variables, uneven_details, log_file = path), error = identity)

  expect_s3_class(err, "mockdata_problems")
  expect_equal(ids_of(err), c(sex = "proportions_adjusted", smoke = "proportions_adjusted"))
  expect_equal(read_log(path)$Status[1], "stopped")
  expect_equal(read_log(path)$`Variables-returned`[1], "0")

  # The warning about skipped variables repeats records and does not add one.
  err <- tryCatch(
    run(mixed_variables, mixed_details, on_problem = "skip", log_file = path), error = identity
  )
  expect_equal(ids_of(err), c(years_a = "range_unreadable"))
  expect_equal(read_log(path)$Status[1], "stopped")
})

test_that("a run that the caller stops at a warning is not recorded as completed", {
  path <- tempfile()
  result <- tryCatch(
    run(uneven_variables, uneven_details, log_file = path), warning = function(w) "stopped here"
  )

  expect_equal(result, "stopped here")
  expect_equal(read_log(path)$Status[1], "stopped")
  suppressWarnings(run(uneven_variables, uneven_details, log_file = path))
  expect_equal(read_log(path)$Status[1], "completed")
})

test_that("each formula keeps its own record of a warning or an error", {
  variables <- log_variables(c("x", "y"))
  details <- log_details(c("x", "y"), "copy", mockFormula = "sqrt(-1)")
  result <- catch_warnings(run(variables, details))
  problems <- mock_data_problems(result$value)

  expect_equal(problems$where, c("x", "y"))
  expect_equal(problems$id, rep("formula_warning", 2))
  expect_length(result$warnings, 1)
  expect_match(result$warnings, "2 variables ('x', 'y')", fixed = TRUE)

  details$mockFormula <- "cut(1, breaks = c(1, 1, 5))"
  problems <- mock_data_problems(tryCatch(run(variables, details), error = identity))
  expect_equal(problems$where, "x")
  expect_equal(problems$id, "formula_failed")
})

test_that("a run without problems gives no warning and no records", {
  expect_no_warning(data <- run(mixed_variables[1, ], mixed_details))
  expect_equal(nrow(mock_data_problems(data)), 0)
})

# ---- mock_data_problems() ----------------------------------------------------

test_that("mock_data_problems() reads records from data and from an error", {
  columns <- c("level", "id", "where", "problem", "cause", "action")
  data <- suppressWarnings(run(uneven_variables, uneven_details))
  err <- tryCatch(run(mixed_variables, mixed_details), error = identity)

  expect_named(mock_data_problems(data), columns)
  expect_equal(mock_data_problems(data)$where, c("sex", "smoke"))
  expect_equal(mock_data_problems(data)$level, c("warning", "warning"))
  expect_named(mock_data_problems(err), columns)
  expect_equal(mock_data_problems(err)$level, "error")
  expect_error(mock_data_problems(1), "data frame or an error")
})

test_that("a variable left out because it is derived is recorded as information", {
  variables <- log_variables(c("age", "bmi"))
  details <- log_details(c("age", "bmi"), c("[18,85]", "DerivedVar::[age]"), c("copy", "Func::f"))
  expect_message(data <- run(variables, details), "Excluding derived recodeflow variable\\(s\\): bmi")
  problems <- mock_data_problems(data)

  expect_equal(problems$level, "info")
  expect_equal(problems$where, "bmi")
})

# ---- Skipping ----------------------------------------------------------------

test_that("the default is to stop", {
  expect_error(run(mixed_variables, mixed_details), "years_a")
})

test_that("on_problem = \"skip\" returns the other variables and names those skipped", {
  result <- catch_warnings(run(mixed_variables, mixed_details, on_problem = "skip"))

  expect_named(result$value, "age")
  expect_length(result$warnings, 1)
  expect_match(result$warnings, "1 of 2 variables was skipped", fixed = TRUE)
  expect_match(result$warnings, "Variable 'years_a' has no parseable", fixed = TRUE)
  expect_equal(mock_data_problems(result$value)$level, "error")
})

test_that("a variable that needs a skipped variable is skipped too, at any depth", {
  variables <- log_variables(c("age", "years_a", "double_a", "quad_a"))
  details <- log_details(
    c("age", "years_a", "double_a", "quad_a"),
    c("[18,85]", "copy", "DerivedVar::[years_a]", "DerivedVar::[double_a]"),
    mockFormula = c(NA, NA, "years_a * 2", "double_a * 2")
  )
  result <- catch_warnings(run(variables, details, on_problem = "skip"))
  problems <- mock_data_problems(result$value)

  expect_named(result$value, "age")
  expect_equal(problems$where, c("years_a", "double_a", "quad_a"))
  expect_equal(problems$problem[2], "needs 'years_a', which was skipped.")
  expect_equal(problems$problem[3], "needs 'double_a', which was skipped.")
})

test_that("skipping still stops when no variable is left", {
  expect_error(
    run(mixed_variables[2, ], mixed_details, on_problem = "skip"),
    "Variable 'years_a' has no parseable"
  )
})

test_that("skipping gives the same values as removing the variable", {
  skipped <- suppressWarnings(run(mixed_variables, mixed_details, on_problem = "skip"))
  removed <- run(mixed_variables[1, ], mixed_details)

  expect_equal(skipped$age, removed$age)
})

test_that("on_problem is checked", {
  expect_error(run(mixed_variables, mixed_details, on_problem = "ignore"), "on_problem must be")
})

# ---- The legacy generator ----------------------------------------------------

test_that("the legacy generator also lists every failure, or skips on request", {
  variables <- log_variables(c("age", "a", "b"))
  variables$rType <- c("double", "complex", "raw")
  legacy <- function(...) {
    create_mock_data("cycle1", variables, NULL, n = 5, seed = 1, ...)
  }
  err <- suppressWarnings(tryCatch(legacy(), error = identity))

  expect_s3_class(err, "mockdata_problems")
  expect_equal(err$problems$where[err$problems$level == "error"], c("a", "b"))
  expect_named(suppressMessages(suppressWarnings(legacy(on_problem = "skip"))), "age")
})

test_that("a skipped variable stays out when the legacy generator takes over", {
  # The gamma distribution needs the legacy generator, which would draw random
  # numbers for "years_a".
  variables <- transform(mixed_variables, distribution = c("gamma", NA))
  result <- suppressMessages(catch_warnings(run(variables, mixed_details, on_problem = "skip")))
  problems <- mock_data_problems(result$value)

  expect_named(result$value, "age")
  expect_equal(problems$where[problems$level == "error"], "years_a")
  expect_length(grep("1 of 2 variables was skipped", result$warnings), 1)
})

test_that("a formula that needs a skipped variable does not stop the legacy generator", {
  variables <- log_variables(c("age", "years_a", "double_a"), distribution = c("gamma", NA, NA))
  details <- log_details(
    c("age", "years_a", "double_a"), c("[18,85]", "copy", "DerivedVar::[years_a]"),
    mockFormula = c(NA, NA, "years_a * 2")
  )
  data <- suppressMessages(suppressWarnings(run(variables, details, on_problem = "skip")))

  expect_named(data, "age")
})

test_that("with validate = FALSE, each skipped variable is recorded by name", {
  variables <- log_variables(c("a", "b"))
  variables$rType <- c("complex", "raw")
  result <- suppressMessages(catch_warnings(create_mock_data(
    "cycle1", variables, NULL, n = 5, seed = 1, validate = FALSE, on_problem = "skip"
  )))

  expect_equal(dim(result$value), c(5, 0))
  expect_match(result$warnings, "2 of 2 variables were skipped", fixed = TRUE, all = FALSE)
  problems <- mock_data_problems(result$value)
  expect_equal(problems$where[problems$level == "error"], c("a", "b"))
})

# ---- Identifiers -------------------------------------------------------------

test_that("each kind of worksheet problem has its own identifier", {
  variables <- log_variables(
    c("unreadable", "no_rows", "code", "rounded", "wait", "mean", "kind"),
    distribution = c(NA, NA, NA, NA, "exponential", NA, NA),
    mean = c(NA, NA, NA, NA, NA, "high", NA)
  )
  variables$rType[c(4, 7)] <- c("integer", "complex")
  variables$variableType[7] <- "Unknown"
  details <- log_details(
    c("unreadable", "code", "code", "rounded", "rounded", "wait", "mean", "kind"),
    c("copy", "[1,8]", "[97,99)", "[1,8]", "[9.7,9.9]", "[0,9]", "[0,9]", "[0,9]"),
    c("copy", "copy", "NA::b", "copy", "NA::b", "copy", "copy", "copy")
  )
  err <- tryCatch(run(variables, details), error = identity)

  expect_equal(ids_of(err), c(
    unreadable = "range_unreadable", no_rows = "range_missing",
    code = "missing_code_unlistable", rounded = "missing_code_rounded",
    wait = "setting_invalid", mean = "number_unreadable", kind = "type_unsupported"
  ))
})

test_that("problems with categories have identifiers", {
  variables <- log_variables(c("empty", "all_missing", "none"), "Categorical")
  details <- log_details(
    c("empty", "all_missing", "all_missing", "none"),
    c("(3,3)", "[7,9]", "[7,9]", "9"), c("1", "1", "NA::b", "NA::b")
  )
  err <- tryCatch(run(variables, details), error = identity)

  expect_equal(ids_of(err), c(
    empty = "category_range_empty", all_missing = "category_range_empty",
    none = "levels_missing"
  ))
})

test_that("an output type that cannot be generated is skipped or listed by name", {
  variables <- log_variables(c("age", "a", "b"))
  variables$rType <- c("double", "complex", "raw")
  details <- log_details(variables$variable, "[1,8]")
  expected <- c(a = "type_unsupported", b = "type_unsupported")

  expect_equal(ids_of(tryCatch(run(variables, details), error = identity)), expected)
  data <- suppressWarnings(run(variables, details, on_problem = "skip"))
  expect_named(data, "age")
  expect_equal(ids_of(data), expected)
})

test_that("a variable whose codes do not suit its type is skipped by name", {
  variables <- log_variables(c("ok", "a"), "Categorical")
  variables$rType <- "integer"
  details <- log_details(rep(c("ok", "a"), each = 2), c("1", "2", "1", "2147483648"), c("1", "2"))
  data <- suppressWarnings(run(variables, details, on_problem = "skip"))

  expect_named(data, "ok")
  expect_equal(ids_of(data), c(a = "type_unsupported"))
})

test_that("problems between variables name the variable and keep the advice", {
  problems_of <- function(formula) {
    variables <- log_variables(c("a", "b"))
    tryCatch(run(variables, log_details(c("a", "b"), "copy", mockFormula = formula)), error = identity)
  }
  err <- problems_of(c("nowhere + 1", "2"))
  expect_equal(ids_of(err), c(a = "dependency_unknown"))
  expect_match(conditionMessage(err), "validate = FALSE")
  expect_equal(ids_of(problems_of(c("b + 1", "a + 1"))), c(a = "dependency_cycle", b = "dependency_cycle"))
  expect_equal(ids_of(problems_of(c("system('ls')", "2"))), c(a = "setting_invalid"))

  variables <- log_variables("death", "Date", anchor = "entry", followup_min = 1, followup_max = 9, event_prop = 0.5)
  err <- tryCatch(run(variables, log_details("death", "[2001-01-01,2005-12-31]")), error = identity)
  expect_equal(ids_of(err), c(death = "dependency_unknown"))
})

test_that("each variable without a source name has a record", {
  variables <- log_variables(c("a", "b"), variableStart = "cycle2::X")
  err <- tryCatch(
    run(variables, log_details(c("a", "b"), "[1,8]"), column_names = "source"), error = identity
  )

  expect_equal(ids_of(err), c(a = "source_name_missing", b = "source_name_missing"))
})

test_that("a variable left out with another has the identifier for that", {
  variables <- log_variables(c("bad", "good", "z"))
  details <- log_details(
    c("bad", "good", "z"), c("copy", "[1,8]", "DerivedVar::[bad]"),
    mockFormula = c(NA, NA, "bad + 2")
  )
  data <- suppressWarnings(run(variables, details, on_problem = "skip"))

  expect_equal(ids_of(data), c(bad = "range_unreadable", z = "dependency_skipped"))
})

test_that("warnings and information have identifiers", {
  variables <- rbind(uneven_variables, log_variables(c("bmi")))
  details <- rbind(uneven_details, log_details("bmi", "DerivedVar::[age]", "Func::f", proportion = NA))
  data <- suppressMessages(suppressWarnings(run(variables, details)))

  expect_equal(
    ids_of(data)[c("sex", "smoke", "bmi")],
    c(sex = "proportions_adjusted", smoke = "proportions_adjusted", bmi = "derived_left_out")
  )
})

test_that("an error without a record has the identifier \"other\"", {
  err <- tryCatch(run(transform(mixed_variables, role = "disabled"), mixed_details), error = identity)

  expect_equal(mock_data_problems(err)$id, "other")
  expect_equal(mock_data_problems(simpleError("boom"))$id, "other")
})

test_that("the legacy generator keeps identifiers", {
  variables <- log_variables(c("a", "b"))
  variables$rType <- c("complex", NA)
  data <- suppressMessages(suppressWarnings(create_mock_data(
    "cycle1", variables, NULL, n = 5, seed = 1, validate = FALSE
  )))

  expect_equal(ids_of(data), c(a = "type_unsupported", b = "type_unsupported"))
})

test_that("every identifier in the code is on the documented list", {
  raisers <- c(".problem", ".stop_problem", ".warn_problem", ".inform_problem")
  used <- character(0)
  look <- function(x) {
    if (is.call(x)) {
      if (is.name(x[[1]]) && as.character(x[[1]]) %in% raisers && is.character(x[[2]])) {
        used <<- c(used, x[[2]])
      }
      for (part in as.list(x)) if (!missing(part)) look(part)
    }
  }
  namespace <- asNamespace("MockData")
  for (name in ls(namespace, all.names = TRUE)) {
    if (is.function(namespace[[name]])) look(body(namespace[[name]]))
  }

  expect_setequal(setdiff(used, ""), setdiff(names(.problem_ids), "other"))
})

# ---- The run file ------------------------------------------------------------

test_that("no file is written unless asked for", {
  folder <- tempfile("run-log-")
  dir.create(folder)
  old <- setwd(folder)
  on.exit(setwd(old))
  run(mixed_variables[1, ], mixed_details)

  expect_length(list.files(folder), 0)
})

test_that("the run file records the run, the versions, the seed and the problems", {
  path <- tempfile(fileext = ".txt")
  suppressWarnings(run(mixed_variables, mixed_details, on_problem = "skip", log_file = path))
  log <- read_log(path)

  expect_equal(nrow(log), 2)
  expect_equal(log$Status[1], "completed")
  expect_equal(log$Database[1], "cycle1")
  expect_equal(log$Seed[1], "1")
  expect_equal(log$Rows[1], "20")
  expect_equal(log$`Variables-returned`[1], "1")
  expect_equal(log$`MockData-version`[1], as.character(utils::packageVersion("MockData")))
  expect_equal(log$`R-version`[1], as.character(getRversion()))
  expect_equal(log$Errors[1], "1")
  expect_equal(log$Warnings[1], "0")
  expect_equal(log$Level[2], "error")
  expect_equal(log$Id[2], "range_unreadable")
  expect_equal(log$Where[2], "years_a")
  expect_match(log$Problem[2], "no parseable continuous range")
  expect_match(log$Cause[2], "recStart is 'copy'", fixed = TRUE)
})

test_that("the run file is written when the run stops", {
  path <- tempfile(fileext = ".txt")
  expect_error(run(mixed_variables, mixed_details, log_file = path))
  log <- read_log(path)

  expect_equal(log$Status[1], "stopped")
  expect_equal(log$Where[2], "years_a")
})

test_that("an error without records is still written to the run file", {
  path <- tempfile(fileext = ".txt")
  expect_error(run(transform(mixed_variables, role = "disabled"), mixed_details, log_file = path))
  log <- read_log(path)

  expect_equal(log$Status[1], "stopped")
  expect_match(log$Problem[2], "No variables matched")
})

test_that("worksheet checksums match the files and change with the content", {
  worksheet <- tempfile(fileext = ".csv")
  utils::write.csv(mixed_variables[1, ], worksheet, row.names = FALSE)
  first <- tempfile(); second <- tempfile()
  run(worksheet, mixed_details, log_file = first)
  run(worksheet, transform(mixed_details, recStart = "[20,30]"), log_file = second)
  first <- read_log(first); second <- read_log(second)

  expect_equal(first$`Variables-md5`[1], unname(tools::md5sum(worksheet)))
  expect_equal(first$`Variables-source`[1], basename(worksheet))
  expect_equal(first$`Details-source`[1], "data frame")
  expect_equal(first$`Variables-md5`[1], second$`Variables-md5`[1])
  expect_false(first$`Details-md5`[1] == second$`Details-md5`[1])
})

test_that("the run file does not show folder names", {
  worksheet <- tempfile(fileext = ".csv")
  utils::write.csv(mixed_variables[1, ], worksheet, row.names = FALSE)
  path <- tempfile()
  run(worksheet, mixed_details, log_file = path)

  expect_false(any(grepl(dirname(worksheet), readLines(path), fixed = TRUE)))
})

test_that("a run file replaces an earlier run file but no other file", {
  path <- tempfile()
  run(mixed_variables[1, ], mixed_details, log_file = path)
  run(mixed_variables[1, ], mixed_details, log_file = path)
  expect_equal(nrow(read_log(path)), 1)

  other <- tempfile()
  writeLines("variable,recStart", other)
  expect_error(run(mixed_variables[1, ], mixed_details, log_file = other), "not a MockData run file")
  expect_equal(readLines(other), "variable,recStart")

  for (text in list("MockData-runbook for my study", c("MockData-run: 1", "", "My own notes"))) {
    writeLines(text, other)
    expect_error(run(mixed_variables[1, ], mixed_details, log_file = other), "not a MockData run file")
    expect_equal(readLines(other), text)
  }
})

test_that("a run file that cannot be written leaves the earlier one and the data", {
  folder <- tempfile("run-log-")
  dir.create(folder)
  path <- file.path(folder, "log.txt")
  run(mixed_variables[1, ], mixed_details, log_file = path)
  before <- readLines(path)
  Sys.chmod(folder, "555")
  on.exit(Sys.chmod(folder, "755"))
  skip_if(file.access(folder, 2) == 0, "this user can write to any folder")

  result <- catch_warnings(run(mixed_variables[1, ], mixed_details, log_file = path))
  expect_named(result$value, "age")
  expect_match(result$warnings, "run file could not be written", all = FALSE)
  expect_equal(readLines(path), before)
  expect_equal(list.files(folder, all.files = TRUE, no.. = TRUE), "log.txt")
})

test_that("settings that are not valid are not copied to the run file", {
  path <- tempfile()
  expect_error(create_mock_data(
    "cycle1", mixed_variables[1, ], mixed_details,
    n = c("SYNTHETIC_1", "SYNTHETIC_2"), seed = list("SYNTHETIC_3"), log_file = path
  ))
  log <- read_log(path)

  expect_equal(log$Rows[1], "not valid")
  expect_equal(log$Seed[1], "not valid")
  expect_false(any(grepl("SYNTHETIC", readLines(path))))
})

test_that("large numbers are written in full", {
  expect_equal(.log_number(100000), "100000")
})

test_that("the run file says what it may quote", {
  path <- tempfile()
  run(mixed_variables[1, ], mixed_details, log_file = path)
  expect_match(read_log(path)$Note[1], "worksheet cells and file names.*before sharing")
})

test_that("a worksheet that cannot be given a checksum does not affect the run", {
  variables <- mixed_variables[1, ]
  variables$extra <- list(c("q", "p"))
  path <- tempfile()
  expect_no_warning(data <- run(variables, mixed_details, log_file = path))
  expect_named(data, "age")
  expect_equal(read_log(path)$Status[1], "completed")

  err <- tryCatch(run(variables, mixed_details[2, ], log_file = path), error = identity)
  expect_match(conditionMessage(err), "'age'")
  expect_equal(read_log(path)$Status[1], "stopped")
})

test_that("a log_file that cannot be written stops before any work", {
  expect_error(
    run(mixed_variables[1, ], mixed_details, log_file = file.path(tempfile(), "log.txt")),
    "folder does not exist"
  )
  expect_error(run(mixed_variables[1, ], mixed_details, log_file = 1), "log_file must be")
})

test_that("a blank or missing worksheet path does not hide the real error", {
  for (worksheet in list("", NA_character_)) {
    path <- tempfile()
    result <- catch_warnings(tryCatch(run(worksheet, mixed_details, log_file = path), error = identity))

    expect_s3_class(result$value, "error")
    expect_length(result$warnings, 0)
    expect_equal(read_log(path)$Status[1], "stopped")
  }
})
