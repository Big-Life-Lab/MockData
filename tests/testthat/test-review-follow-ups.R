# Items left for later in the reviews of PRs 75 to 77.

follow_up_problems <- function(...) {
  spec <- mock_spec(..., validate = FALSE)
  err <- tryCatch(validate_mock_spec(spec), error = identity)
  records <- mock_data_problems(err)
  stats::setNames(records$id, records$where)
}

test_that("an R missing value can be a missing code of a number", {
  for (rtype in c("integer", "double")) {
    spec <- mock_continuous("x", range = c(1, 8), rtype = rtype, missing_codes = NA_real_, missing_proportions = 0.1)
    out <- postprocess_mock_data(generate_mock_data_native(spec, 100, seed = 1), spec, seed = 1)
    expect_equal(sum(is.na(out$x)), 10)
  }
  # The text "NA" is not a number, and still stops.
  expect_error(mock_continuous("x", range = c(1, 8), rtype = "integer", missing_codes = "NA", missing_proportions = 0.1), "missing codes")
})

test_that("only variables that need each other are called a cycle", {
  ids <- follow_up_problems(
    mock_spec_formula("x", "y + 1"), mock_spec_formula("y", "x + 1"), mock_spec_formula("z", "y * 2"), mock_spec_formula("w", "z + 1")
  )
  expect_equal(ids[c("x", "y", "z", "w")], c(x = "dependency_cycle", y = "dependency_cycle", z = "dependency_blocked", w = "dependency_blocked"))
})

test_that("every formula with an unknown input is reported", {
  ids <- follow_up_problems(mock_spec_formula("x", "a + 1"), mock_spec_formula("y", "b + 1"))
  expect_equal(ids[c("x", "y")], c(x = "dependency_unknown", y = "dependency_unknown"))
})

test_that("a formula with an unknown input does not hide one with a forbidden function", {
  ids <- follow_up_problems(mock_spec_formula("x", "a + 1"), mock_spec_formula("y", "system('ls')"))
  expect_equal(ids[c("x", "y")], c(x = "dependency_unknown", y = "setting_invalid"))
})

test_that("whole-number garbage values are equally likely", {
  spec <- mock_spec(mock_spec_continuous("a", range = c(10, 99), rtype = "integer", garbage = list(low = list(proportion = 1, range = "(1.0,5.0)"))))
  out <- postprocess_mock_data(generate_mock_data_native(spec, 20000, seed = 1), spec, seed = 1)
  shares <- prop.table(table(out$a))
  expect_equal(names(shares), c("2", "3", "4"))
  expect_true(all(abs(shares - 1 / 3) < 0.02))
})

test_that("a failure to write the run file keeps the records when warnings are errors", {
  variables <- data.frame(variable = c("sex", "smoke"), variableType = "Categorical", rType = "integer", role = "enabled")
  details <- data.frame(variable = rep(c("sex", "smoke"), each = 2), recStart = c("1", "2"), recEnd = c("1", "2"), proportion = 0.4)
  path <- withr::local_tempfile()
  withr::local_options(warn = 2)
  # Another program takes the file name after the first check.
  err <- tryCatch(withCallingHandlers(
    create_mock_data("cycle1", variables, details, n = 20, seed = 1, log_file = path),
    warning = function(w) if (inherits(w, "mockdata_problems")) {
      writeLines("unrelated", path)
      invokeRestart("muffleWarning")
    }
  ), error = identity)
  records <- mock_data_problems(err)
  expect_equal(sum(records$id == "proportions_adjusted"), 2)
  expect_match(conditionMessage(err), "run file")
  expect_equal(readLines(path), "unrelated")
})

test_that("separate cycles are listed separately, without the variables between them", {
  spec <- mock_spec(
    mock_spec_formula("a", "b + 1"), mock_spec_formula("b", "a + 1"),
    mock_spec_formula("between", "a * 2"),
    mock_spec_formula("d", "e + between"), mock_spec_formula("e", "d + 1"),
    validate = FALSE
  )
  records <- mock_data_problems(tryCatch(validate_mock_spec(spec), error = identity))
  cause <- stats::setNames(records$problem, records$where)
  id <- stats::setNames(records$id, records$where)
  expect_equal(id[["between"]], "dependency_blocked")
  expect_equal(unname(id[c("a", "b", "d", "e")]), rep("dependency_cycle", 4))
  expect_match(cause[["a"]], "among: a, b$")
  expect_match(cause[["d"]], "among: d, e$")
})

test_that("an R missing value can be a missing code of every type", {
  missing_rows <- function(spec) {
    out <- postprocess_mock_data(generate_mock_data_native(mock_spec(spec), 100, seed = 1), mock_spec(spec), seed = 1)
    out$x
  }
  answer <- missing_rows(mock_spec_categorical("x", levels = c("1", "0"), rtype = "logical", missing_codes = NA, missing_proportions = 0.1))
  expect_type(answer, "logical")
  expect_equal(sum(is.na(answer)), 10)
  expect_true(all(c(TRUE, FALSE) %in% answer))
  for (rtype in c("factor", "character", "integer")) {
    x <- missing_rows(mock_spec_categorical("x", levels = c("1", "2"), rtype = rtype, missing_codes = NA, missing_proportions = 0.1))
    expect_equal(sum(is.na(x)), 10)
    if (rtype == "factor") expect_false(anyNA(levels(x)))
  }
  date <- missing_rows(mock_spec_date("x", range = as.Date(c("2005-01-01", "2005-12-31")), missing_codes = NA, missing_proportions = 0.1))
  expect_s3_class(date, "Date")
  expect_equal(sum(is.na(date)), 10)
})

test_that("a formula with an unknown input does not hide a cycle elsewhere", {
  ids <- follow_up_problems(mock_spec_formula("x", "y + 1"), mock_spec_formula("y", "x + 1"), mock_spec_formula("z", "u + 1"))
  expect_equal(ids[c("x", "y", "z")], c(x = "dependency_cycle", y = "dependency_cycle", z = "dependency_unknown"))
  spec <- mock_spec(mock_spec_formula("x", "y + 1"), mock_spec_formula("y", "x + 1"), mock_spec_formula("z", "u + 1"), validate = FALSE)
  errors <- paste(validate_mock_spec(spec, strict = FALSE)$errors, collapse = " ")
  expect_match(errors, "among: x, y")
  expect_match(errors, "'z' references unknown")
})
