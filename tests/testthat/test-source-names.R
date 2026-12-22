# tests/testthat/test-source-names.R
# column_names = "source" names columns as recodeflow::rec_with_table() expects
# to find them (#67).

source_metadata <- function() {
  list(
    variables = data.frame(
      variable = c("smoker", "weight", "age_group", "age_copy"),
      variableType = c("Categorical", "Continuous", "Categorical", "Categorical"),
      rType = c("factor", "double", "factor", "factor"),
      role = "enabled",
      databaseStart = "cycle1, cycle2",
      variableStart = c("cycle1::SMKA_1, cycle2::SMKC_1", "[WGT]",
                        "cycle1::AGEA, [AGE]", "cycle1::AGEA, [AGE]"),
      stringsAsFactors = FALSE
    ),
    details = data.frame(
      variable = rep(c("smoker", "weight", "age_group", "age_copy"), each = 2),
      databaseStart = "cycle1, cycle2",
      recStart = c("1", "2", "[40,120]", "999", "1", "2", "1", "2"),
      recEnd = c("1", "2", "copy", "NA::b", "1", "2", "1", "2"),
      stringsAsFactors = FALSE
    )
  )
}

generate_source <- function(md, database = "cycle1", ...) {
  create_mock_data(database, md$variables, md$details, n = 20, seed = 1,
                   column_names = "source", ...)
}

test_that("harmonized names stay the default", {
  md <- source_metadata()
  default <- create_mock_data("cycle1", md$variables, md$details, n = 20, seed = 1)
  expect_named(default, md$variables$variable)
  expect_identical(
    default,
    create_mock_data("cycle1", md$variables, md$details, n = 20, seed = 1,
                     column_names = "harmonized")
  )
  expect_error(
    create_mock_data("cycle1", md$variables, md$details, column_names = "raw"),
    "column_names"
  )
})

test_that("both forms of variableStart give the source name for each database", {
  md <- source_metadata()
  one <- suppressMessages(generate_source(md, "cycle1"))
  two <- suppressMessages(generate_source(md, "cycle2"))
  expect_named(one, c("SMKA_1", "WGT", "AGEA"))
  expect_named(two, c("SMKC_1", "WGT", "AGE"))
})

test_that("only the names change", {
  md <- source_metadata()
  default <- create_mock_data("cycle1", md$variables, md$details, n = 20, seed = 1)
  source <- suppressMessages(generate_source(md))
  expect_identical(source$SMKA_1, default$smoker)
  expect_identical(source$AGEA, default$age_group)
})

test_that("variables that share a source give one column and a message", {
  md <- source_metadata()
  expect_message(generate_source(md), "AGEA.*age_group.*age_copy")
})

test_that("diagnostics follow the column names", {
  md <- source_metadata()
  result <- suppressMessages(generate_source(md))
  diagnostics <- attr(result, "mockdata_diagnostics")
  expect_named(diagnostics$variables, names(result))
  expect_identical(diagnostics$variables$SMKA_1$harmonized_variable, "smoker")
})

test_that("the details sheet wins, because rec_with_table() reads it", {
  md <- source_metadata()
  md$details$variableStart <- c(rep("cycle1::SMK_NEW, [SMK]", 2), rep("[WGT]", 2), rep("[AGE]", 4))
  result <- suppressMessages(generate_source(md))
  expect_named(result, c("SMK_NEW", "WGT", "AGE"))
})

test_that("a variable with no source for the database stops, and all are named", {
  md <- source_metadata()
  md$variables$variableStart[1:2] <- c("cycle2::SMKC_1", "cycle2::WGT")
  expect_error(generate_source(md), "smoker, weight.*cycle1")
  md$variables$variableStart <- NULL
  expect_error(generate_source(md), "variableStart")
})

test_that("a database name that begins with another is not confused with it", {
  md <- source_metadata()
  md$variables$variableStart[1] <- "cycle1_m::WRONG, cycle1::RIGHT"
  expect_true("RIGHT" %in% names(suppressMessages(generate_source(md))))
})

test_that("spaces around the source name are ignored, as recodeflow does", {
  md <- source_metadata()
  md$variables$variableStart[1:2] <- c("cycle1:: SMKA_1 , cycle2::SMKC_1", "[ WGT ]")
  expect_named(suppressMessages(generate_source(md)), c("SMKA_1", "WGT", "AGEA"))
})

test_that("variables with no single source keep their own name", {
  md <- source_metadata()
  md$variables$variableStart <- c("", "DerivedVar::[A, B]", "cycle1::[AGEA, AGEB]", "[AGE]")
  expect_named(suppressMessages(generate_source(md)), c("smoker", "weight", "age_group", "AGE"))
})

test_that("the legacy generator also returns source names", {
  md <- source_metadata()
  result <- suppressWarnings(suppressMessages(generate_source(md, validate = FALSE)))
  expect_named(result, c("SMKA_1", "WGT", "AGEA"))
})

test_that("rec_with_table() finds every source variable", {
  skip_if_not_installed("recodeflow")
  md <- source_metadata()
  md$variables <- md$variables[1:2, ]
  md$variables$label <- md$variables$labelLong <- md$variables$variable
  md$variables$units <- "N/A"
  md$details <- md$details[1:4, ]
  md$details <- transform(
    md$details,
    variableStart = rep(md$variables$variableStart, each = 2),
    typeStart = rep(c("cat", "cont"), each = 2), typeEnd = rep(c("cat", "cont"), each = 2),
    dummyVariable = "N/A", numValidCat = "N/A", catLabel = "", catLabelLong = "",
    units = "N/A", notes = ""
  )
  data <- suppressMessages(generate_source(md, "cycle2"))
  # recodeflow is not a declared dependency, so it is not called with `::`.
  rec_with_table <- getExportedValue("recodeflow", "rec_with_table")
  warned <- character(0)
  recoded <- withCallingHandlers(
    suppressMessages(rec_with_table(data, md$variables, database_name = "cycle2",
                                    variable_details = md$details)),
    warning = function(w) {
      warned <<- c(warned, conditionMessage(w))
      invokeRestart("muffleWarning")
    }
  )
  expect_length(warned, 0)
  expect_identical(as.character(recoded$smoker), as.character(data$SMKC_1))
  expect_equal(as.numeric(recoded$weight), data$WGT)
})
