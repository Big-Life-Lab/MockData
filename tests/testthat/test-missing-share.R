# One share of missing codes for every type of variable (#71).

share_sheets <- function(proportion = NULL) {
  variables <- data.frame(
    variable = c("sex", "age"), variableType = c("Categorical", "Continuous"),
    rType = c("factor", "double"), role = "enabled",
    databaseStart = "cycle1", variableStart = c("[SEX]", "[AGE]")
  )
  details <- data.frame(
    variable = rep(c("sex", "age"), c(5, 4)), databaseStart = "cycle1",
    recStart = c("1", "2", "6", "[7,9]", "else", "[12,102]", "996", "[997,999]", "else"),
    recEnd = c("1", "2", "NA::a", "NA::b", "NA::b", "copy", "NA::a", "NA::b", "NA::b")
  )
  if (!is.null(proportion)) details$proportion <- proportion
  list(variables = variables, details = details)
}

shares <- function(sheets, ...) {
  mock <- create_mock_data("cycle1", sheets$variables, sheets$details, n = 5000, seed = 1, ...)
  c(sex = mean(mock$sex %in% 6:9), age = mean(mock$age >= 996))
}

test_that("missing_share gives categorical and continuous variables the same share", {
  expect_equal(shares(share_sheets(), missing_share = 0.02), c(sex = 0.02, age = 0.02), tolerance = 0.05)
  expect_equal(shares(share_sheets(), missing_share = 0), c(sex = 0, age = 0))
})

test_that("without missing_share the output is unchanged", {
  sheets <- share_sheets()
  found <- shares(sheets)
  expect_equal(found[["age"]], 0)
  expect_equal(found[["sex"]], 0.5, tolerance = 0.05)
})

test_that("valid categories share the rest equally", {
  sheets <- share_sheets()
  mock <- create_mock_data("cycle1", sheets$variables, sheets$details, n = 5000, seed = 1, missing_share = 0.1)
  expect_equal(mean(mock$sex == "1"), 0.45, tolerance = 0.05)
})

test_that("a proportion in the worksheet takes priority, one variable at a time", {
  sheets <- share_sheets(c(0.4, 0.3, 0.2, 0.1, NA, NA, NA, NA, NA))
  expect_equal(shares(sheets, missing_share = 0.05), c(sex = 0.3, age = 0.05), tolerance = 0.05)
})

test_that("rows for other databases do not count", {
  sheets <- share_sheets(rep(NA_real_, 9))
  other <- sheets$details[1:4, ]
  other$databaseStart <- "cycle2"
  other$proportion <- 0.25
  sheets$details <- rbind(sheets$details, other)
  expect_equal(shares(sheets, missing_share = 0.05), c(sex = 0.05, age = 0.05), tolerance = 0.05)
})

test_that("the older generator follows the same rule", {
  expect_equal(
    shares(share_sheets(), missing_share = 0.02, validate = FALSE),
    c(sex = 0.02, age = 0.02), tolerance = 0.3
  )
})

test_that("a specification built from the worksheets follows the same rule", {
  sheets <- share_sheets()
  spec <- mock_spec_from_recodeflow(sheets$variables, sheets$details, "cycle1", missing_share = 0.02)
  expect_equal(sum(spec$variables$sex$missing_proportions), 0.02)
  expect_equal(sum(spec$variables$age$missing_proportions), 0.02)
})

test_that("missing_share must be a share", {
  sheets <- share_sheets()
  for (bad in list(1, -0.1, NA_real_, "0.1", c(0.1, 0.2))) {
    expect_error(shares(sheets, missing_share = bad), "missing_share must be one number from 0 up to, but not including, 1")
  }
})

test_that("the run file records missing_share", {
  sheets <- share_sheets()
  path <- tempfile(fileext = ".txt")
  on.exit(unlink(path))
  create_mock_data("cycle1", sheets$variables, sheets$details, n = 5, seed = 1, missing_share = 0.02, log_file = path)
  expect_true(any(grepl("^Missing-share: 0.02$", readLines(path))))
})
