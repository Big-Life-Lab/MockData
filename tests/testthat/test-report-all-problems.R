# #72: one error lists every variable that cannot be generated, with reasons.

problem_variables <- function(names, types = "Continuous", ...) {
  data.frame(
    variable = names, variableType = types,
    rType = ifelse(types == "Categorical", "factor", "double"),
    role = "enabled", databaseStart = "cycle1",
    ..., stringsAsFactors = FALSE
  )
}

problem_details <- function(names, rec_start, rec_end = "copy") {
  data.frame(
    variable = names, databaseStart = "cycle1", recStart = rec_start,
    recEnd = rec_end, stringsAsFactors = FALSE
  )
}

issue_variables <- problem_variables(
  c("sex", "years_a", "years_b"), c("Categorical", "Continuous", "Continuous")
)
issue_details <- problem_details(
  c("sex", "sex", "years_a", "years_b"), c("1", "2", "copy", "copy"),
  c("1", "2", "copy", "copy")
)

catch_problems <- function(expr) tryCatch(expr, error = identity)

test_that("one error lists every variable that cannot be generated (#72)", {
  err <- catch_problems(
    create_mock_data("cycle1", issue_variables, issue_details, n = 5, seed = 1)
  )
  text <- conditionMessage(err)

  expect_match(text, "2 of 3 variables cannot be generated", fixed = TRUE)
  expect_match(text, "'years_a'", fixed = TRUE)
  expect_match(text, "'years_b'", fixed = TRUE)
  expect_match(text, "has no parseable continuous range in recStart", fixed = TRUE)
  expect_no_match(text, "'sex'", fixed = TRUE)
  expect_match(text, "validate = FALSE", fixed = TRUE)
})

test_that("the error says what the worksheet holds and what to write instead", {
  text <- conditionMessage(catch_problems(
    mock_spec_from_recodeflow(issue_variables[2, ], issue_details)
  ))

  expect_match(text, "recStart is 'copy'", fixed = TRUE)
  expect_match(text, "such as [0,100]", fixed = TRUE)
})

test_that("a variable without detail rows is told apart from one with only missing codes", {
  variables <- problem_variables(c("absent", "only_missing"))
  details <- problem_details("only_missing", "99", "NA::b")
  problems <- catch_problems(mock_spec_from_recodeflow(variables, details))$problems

  expect_equal(problems$where, c("absent", "only_missing"))
  expect_match(problems$cause[1], "no matching rows")
  expect_match(problems$cause[2], "only missing codes")
})

test_that("one problem is reported without a count or a list", {
  err <- catch_problems(mock_spec_from_recodeflow(issue_variables[1:2, ], issue_details))

  expect_match(conditionMessage(err), "^Variable 'years_a' has no parseable")
})

test_that("the error carries the problems as a data frame", {
  err <- catch_problems(
    create_mock_data("cycle1", issue_variables, issue_details, n = 5, seed = 1)
  )

  expect_s3_class(err, "mockdata_problems")
  expect_named(err$problems, c("level", "id", "where", "problem", "cause", "action"))
  expect_equal(err$problems$where, c("years_a", "years_b"))
  expect_equal(err$problems$level, c("error", "error"))
})

test_that("invalid settings are listed with unreadable worksheet rows", {
  variables <- problem_variables(
    c("years_a", "wait"),
    distribution = c(NA, "exponential")
  )
  details <- problem_details(c("years_a", "wait"), c("copy", "[0,100]"))
  problems <- catch_problems(mock_spec_from_recodeflow(variables, details))$problems

  expect_equal(problems$where, c("years_a", "wait"))
  expect_match(problems$problem[2], "requires rate > 0", fixed = TRUE)
})

test_that("variables with the same problem share one line, and others keep their own", {
  variables <- problem_variables(c("years_a", "years_b", "years_c"))
  details <- problem_details(c("years_a", "years_b", "years_c"), c("copy", "copy", "N/A"))
  text <- conditionMessage(catch_problems(mock_spec_from_recodeflow(variables, details)))
  lines <- strsplit(text, "\n")[[1]]

  expect_length(lines, 3)
  expect_match(lines[2], "^- 2 variables \\('years_a', 'years_b'\\): has no parseable")
  expect_match(lines[3], "^- Variable 'years_c' has no parseable")
})

test_that("a problem record does not repeat the variable name", {
  problems <- catch_problems(
    mock_spec_from_recodeflow(issue_variables, issue_details)
  )$problems

  expect_equal(problems$problem[1], "has no parseable continuous range in recStart.")
  expect_equal(problems$problem[1], problems$problem[2])
})

test_that("an error that does not name its variable is given the name", {
  err <- structure(
    class = c("simpleError", "error", "condition"),
    list(message = "subscript out of bounds", call = NULL)
  )

  expect_equal(.format_problems(.as_problem(err, "age")), "Variable 'age' failed: subscript out of bounds")
})

test_that("a list too long for an R error is also printed in full", {
  names <- sprintf("long_variable_name_%02d", 1:60)
  variables <- problem_variables(names)
  details <- problem_details(names, "copy")
  printed <- character(0)
  err <- withCallingHandlers(
    catch_problems(create_mock_data("cycle1", variables, details, n = 5, seed = 1)),
    message = function(m) {
      printed <<- c(printed, conditionMessage(m))
      invokeRestart("muffleMessage")
    }
  )

  expect_length(printed, 1)
  absent_from <- function(text) names[!vapply(names, grepl, logical(1), x = text)]
  expect_equal(absent_from(printed), character(0))
  expect_equal(absent_from(conditionMessage(err)), character(0))
  expect_match(conditionMessage(err), "^60 of 60 variables cannot be generated \\(full list printed above\\)")
})

test_that("a short list is not printed twice", {
  expect_no_message(catch_problems(
    create_mock_data("cycle1", issue_variables, issue_details, n = 5, seed = 1)
  ))
})

garbage_variables <- function(names, proportion, range) {
  problem_variables(names, garbage_high_prop = proportion, garbage_high_range = range)
}

test_that("garbage settings that cannot be used are listed before any data are generated", {
  names <- c("no_range", "unreadable", "too_large", "fine", "unused")
  variables <- garbage_variables(
    names, c(0.1, 0.1, 1.5, 0.1, 0), c("", "high", "[60,99]", "[60,99]", "")
  )
  problems <- catch_problems(
    create_mock_data("cycle1", variables, problem_details(names, "[1,5]"), n = 5, seed = 1)
  )$problems

  expect_equal(problems$where, c("no_range", "unreadable", "too_large"))
  expect_match(problems$problem[1], "garbage rule 'high' is missing a range")
  expect_match(problems$problem[2], "garbage range that cannot be read: 'high'")
  expect_match(problems$problem[3], "garbage rule 'high' needs a proportion from 0 to 1")
})

test_that("a garbage range must be dates for a date variable and numbers for others", {
  variables <- problem_variables(
    c("visit", "age"), c("Date", "Continuous"),
    garbage_high_prop = 0.1, garbage_high_range = c("[60,99]", "[2030-01-01,2030-12-31]")
  )
  variables$rType[1] <- "date"
  details <- problem_details(c("visit", "age"), c("[2001-01-01,2001-12-31]", "[1,5]"))
  problems <- catch_problems(
    create_mock_data("cycle1", variables, details, n = 5, seed = 1)
  )$problems

  expect_equal(problems$where, c("visit", "age"))
  expect_match(problems$problem, "garbage range")
})

test_that("garbage proportions and bounds that cannot work are listed", {
  names <- c("both", "reversed", "endless", "negative", "fine")
  variables <- garbage_variables(
    names, c(0.7, 0.7, 0.1, -0.5, 0.7), c("[200,300]", "[3.5,1.5]", "[60,Inf]", "", "[200,300]")
  )
  variables$garbage_low_prop <- c(0.6, NA, NA, NA, 0.3)
  variables$garbage_low_range <- c("[0,5]", "", "", "", "[0,5]")
  problems <- catch_problems(
    create_mock_data("cycle1", variables, problem_details(names, "[10,99]"), n = 20, seed = 1)
  )$problems

  expect_equal(problems$where, c("both", "reversed", "endless", "negative"))
  expect_match(problems$problem[1], "garbage proportions add up to more than 1")
  expect_match(problems$problem[2], "garbage range '\\[3.5,1.5\\]'.*lower limit")
  expect_match(problems$problem[3], "garbage range")
  expect_match(problems$problem[4], "needs a proportion from 0 to 1")
})

test_that("output types that cannot be generated are listed together", {
  variables <- problem_variables(
    c("age", "a", "b", "sex", "day"), c("Continuous", "Continuous", "Continuous", "Categorical", "Date")
  )
  variables$rType <- c("double", "complex", "raw", "complex", "date")
  details <- problem_details(
    variables$variable, c("[1,8]", "[1,8]", "[1,8]", "1", "[2001-01-01,2001-12-31]")
  )
  problems <- catch_problems(
    create_mock_data("cycle1", variables, details, n = 5, seed = 1)
  )$problems

  expect_equal(problems$where, c("a", "b", "sex"))
  expect_match(problems$problem[1], "has rType 'complex'.*continuous.*integer, double, numeric")
  expect_match(problems$problem[3], "has rType 'complex'.*categorical.*factor")
})

test_that("categories that do not suit the output type are listed", {
  variables <- problem_variables(c("a", "b", "c", "fine"), "Categorical")
  variables$rType <- c("integer", "double", "logical", "integer")
  details <- problem_details(rep(variables$variable, each = 2), c("1", "A", "2", "B", "0", "5", "1", "2"), "1")
  problems <- catch_problems(mock_spec_from_recodeflow(variables, details))$problems

  expect_equal(problems$where, c("a", "b", "c"))
  expect_match(problems$problem, "categories that do not suit its rType")
  expect_match(problems$problem[1], "'A'")
})

test_that("a garbage range that holds no value is listed, and reversed limits are explained", {
  variables <- garbage_variables(c("a", "b", "c", "d"), 0.7, c("(1,2)", "[10,10)", "[3,1]", "(1,2)"))
  variables$rType <- c("integer", "integer", "integer", "double")
  problems <- catch_problems(mock_spec_from_recodeflow(
    variables, problem_details(variables$variable, "[10,99]")
  ))$problems

  expect_equal(problems$where, c("a", "b", "c"))
  expect_match(problems$problem[1], "garbage range '\\(1,2\\)' with no whole number inside it")
  expect_match(problems$problem[2], "no whole number inside it")
  expect_match(problems$problem[3], "lower limit followed by a higher one")
})

test_that("garbage values stay inside the open ends of a range", {
  variables <- garbage_variables(c("a", "b"), 0.9, c("(1,3)", "[1.5,3.5)"))
  variables$rType <- "integer"
  data <- create_mock_data(
    "cycle1", variables, problem_details(c("a", "b"), "[10,99]"), n = 500, seed = 1
  )

  expect_equal(unique(data$a[data$a < 10]), 2L)
  expect_setequal(data$b[data$b < 10], 2:3)
})

test_that("integer categories that would change or be lost are listed", {
  variables <- problem_variables(c("cut", "large", "endless", "fine"), "Categorical")
  variables$rType <- c("integer", "integer", "double", "integer")
  details <- problem_details(
    rep(variables$variable, each = 2), c("1.1", "1.9", "1", "2147483648", "1", "Inf", "1.0", "-2"), "1"
  )
  problems <- catch_problems(mock_spec_from_recodeflow(variables, details))$problems

  expect_equal(problems$where, c("cut", "large", "endless"))
  expect_match(problems$problem[1], "'1.1'")
  expect_match(problems$problem[2], "'2147483648'")

  # A category that is never drawn does not matter.
  expect_s3_class(
    mock_categorical("a", levels = c("1", "1.5"), proportions = c(1, 0), rtype = "integer"), "mock_spec"
  )
})

test_that("missing codes that do not suit the output type are listed", {
  variables <- problem_variables(c("a", "b"))
  details <- problem_details(rep(c("a", "b"), each = 2), c("[1,8]", "refused", "[1,8]", "99"), c("copy", "NA::b"))
  details$proportion <- c(0.9, 0.1)
  problems <- catch_problems(mock_spec_from_recodeflow(variables, details))$problems

  expect_equal(problems$where, "a")
  expect_match(problems$problem, "missing codes that do not suit its rType 'double', such as 'refused'")
})

test_that("a malformed output type is reported with the other problems", {
  for (rtype in list(NULL, c("double", "integer"), NA_character_, "")) {
    spec <- mock_spec(
      mock_spec_continuous("x", c(1, 5), rtype = rtype),
      mock_spec_categorical("g", c("1", "2"), rtype = rtype),
      mock_spec_formula("f", "x + 1", rtype = rtype),
      mock_spec_continuous("y", c(4, 1)),
      validate = FALSE
    )
    errors <- validate_mock_spec(spec, strict = FALSE)$errors
    expect_length(errors, 4)
    expect_match(errors[1:3], "'(x|g|f)' needs one rType, such as '(double|factor)'")
    expect_match(errors[4], "'y' range lower bound")
    expect_error(validate_mock_spec(spec), "'x' needs one rType.*'y' range lower bound")
  }
})
