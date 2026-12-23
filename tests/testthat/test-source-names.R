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

generate_source <- function(md, database = "cycle1", n = 20, ...) {
  create_mock_data(database, md$variables, md$details, n = n, seed = 1,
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

test_that("the values do not change", {
  md <- source_metadata()
  default <- create_mock_data("cycle1", md$variables, md$details, n = 20, seed = 1)
  source <- suppressMessages(generate_source(md))
  expect_equal(as.character(source$SMKA_1), as.character(default$smoker))
  expect_equal(as.character(source$AGEA), as.character(default$age_group))
  expect_identical(source$WGT, default$weight)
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
  expect_error(generate_source(md), "'smoker', 'weight'.*cycle1")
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

# recodeflow reads a factor by the position of its levels, so 9 in the codes
# 1, 2, 6, 9 would be read as 4.
test_that("source columns are numbers when every code is a number", {
  md <- source_metadata()
  md$details$recStart[1:2] <- c("6", "9")
  result <- suppressMessages(generate_source(md))
  expect_type(result$SMKA_1, "double")
  expect_true(all(result$SMKA_1 %in% c(6, 9)))

  md$details$recStart[1:2] <- c("Y", "N")
  expect_type(suppressMessages(generate_source(md))$SMKA_1, "character")
})

test_that("only the requested database's row in variables gives the source name", {
  md <- source_metadata()
  one <- two <- md$variables[1, ]
  one[c("databaseStart", "variableStart")] <- c("cycle1", "[SMK_ONE]")
  two[c("databaseStart", "variableStart")] <- c("cycle2", "[SMK_TWO]")
  off <- one
  off[c("role", "variableStart")] <- c("disabled", "[SMK_OFF]")
  md$variables <- rbind(off, one, two)
  expect_named(generate_source(md, "cycle1"), "SMK_ONE")
  expect_named(generate_source(md, "cycle2"), "SMK_TWO")
})

# Two variables that read one source: `group` puts it in ranges, `years` copies it.
shared_metadata <- function(years = "[3,60]", group = c("[3,6)", "[6,11)", "[11,60]")) {
  n <- length(group)
  k <- length(years)
  list(
    variables = data.frame(
      variable = c("group", "years"), variableType = c("Categorical", "Continuous"),
      rType = c("factor", "double"), role = "enabled", databaseStart = "cycle1",
      variableStart = "[AGE_FIRST]", stringsAsFactors = FALSE
    ),
    details = data.frame(
      variable = c(rep("group", n + 1), rep("years", k + 1)), databaseStart = "cycle1",
      variableStart = "[AGE_FIRST]", recStart = c(group, "[997,999]", years, "[997,999]"),
      recEnd = c(seq_len(n), "NA::b", rep("copy", k), "NA::b"),
      proportion = c(rep(0.8 / n, n), 0.2, rep(0.8 / k, k), 0.2), stringsAsFactors = FALSE
    )
  )
}

test_that("the chosen source does not depend on the order of the variables", {
  md <- shared_metadata()
  kept <- function(md) {
    data <- suppressMessages(generate_source(md))
    attr(data, "mockdata_diagnostics")$variables$AGE_FIRST$harmonized_variable
  }
  first <- kept(md)
  md$variables <- md$variables[2:1, ]
  expect_equal(kept(md), first)
})

test_that("a continuous variable defined on category codes does not replace the categories", {
  # A survey file holds every documented code, even those that `years` cannot read.
  md <- shared_metadata(years = "1", group = c("1", "2", "3"))
  md$variables <- md$variables[2:1, ]
  expect_warning(data <- suppressMessages(generate_source(md)), "'years'.*2, 3")
  expect_setequal(setdiff(unique(data$AGE_FIRST), 997:999), 1:3)
})

test_that("codes that the generator never draws do not count when choosing", {
  # `years` lists every code, but a continuous variable draws from its first row.
  md <- shared_metadata(years = c("1", "2", "3"), group = c("1", "2", "3"))
  md$details$proportion <- NULL
  for (order in list(1:2, 2:1)) {
    md$variables <- md$variables[order, ]
    values <- suppressMessages(generate_source(md, n = 1000))$AGE_FIRST
    expect_setequal(values[values < 997], 1:3)
  }
})

test_that("values that another variable cannot read give a warning that names it", {
  md <- shared_metadata(years = "[3,80]")
  expect_no_warning(suppressMessages(generate_source(shared_metadata())))

  # Neither variable reads everything that the other one lists.
  md$details$recStart[1] <- "[1,6)"
  expect_warning(
    suppressMessages(generate_source(md)), "AGE_FIRST.*'(years|group)'.*no 'else' row, so it will be missing"
  )
  md$details <- rbind(md$details, transform(md$details[c(1, 5), ], recStart = "else", recEnd = "NA::b"))
  expect_warning(suppressMessages(generate_source(md)), "will use its 'else' row")
})

test_that("variables that can read none of each other's values are an error", {
  expect_error(
    suppressMessages(generate_source(shared_metadata(years = "[100,200]"))),
    "AGE_FIRST.*no values in common"
  )
})

test_that("a conflict is found without a recEnd column", {
  md <- shared_metadata(years = "[100,200]", group = c("1", "2", "3"))
  md$details <- md$details[!grepl("^NA::", md$details$recEnd), ]
  md$details$recEnd <- md$details$proportion <- NULL
  expect_error(suppressMessages(generate_source(md)), "AGE_FIRST.*no values in common")
})

test_that("a valid code that the other variable reads as missing is not in common", {
  md <- shared_metadata(years = "2", group = "1")
  md$details$recStart <- c("1", "2", "2", "1")
  expect_error(suppressMessages(generate_source(md)), "AGE_FIRST.*no values in common")
})

test_that("worksheet rows that the source column cannot reach give a warning", {
  # Each lists a code that the other lacks, so no choice can reach every row.
  md <- shared_metadata(years = "1", group = c("1", "2", "3"))
  md$variables$variableType <- "Categorical"
  md$variables$rType <- "factor"
  md$details$recStart <- c("1", "2", "3", "99", "1", "99")
  md$details <- rbind(md$details, transform(md$details[5, ], recStart = "7", recEnd = "4"))
  expect_warning(
    data <- suppressMessages(generate_source(md, n = 500)),
    "'years' lists values that its source 'AGE_FIRST' never holds.*They are 7"
  )
  expect_false(7 %in% data$AGE_FIRST)
})

test_that("the column type comes from the allowed codes and not from the draw", {
  md <- source_metadata()
  md$variables <- md$variables[1, ]
  md$details <- md$details[c(1, 2, 2), ]
  md$details$recStart <- c("01", "02", "A")
  for (n in c(0, 1, 100)) {
    expect_type(generate_source(md, n = n)$SMKA_1, "character")
  }
  md$details$recStart <- c("1", "2", "9")
  expect_type(generate_source(md, n = 0)$SMKA_1, "double")
})

# ---- Against recodeflow ------------------------------------------------------

skip_without_recodeflow <- function() {
  # Earlier versions cannot read these worksheets.
  skip_if_not_installed("recodeflow", "0.1.2")
}

# recodeflow needs columns that MockData does not use.
recode <- function(data, md, database) {
  variables <- transform(md$variables, label = variable, labelLong = variable, units = "N/A")
  types <- ifelse(variables$variableType == "Continuous", "cont", "cat")
  type <- types[match(md$details$variable, variables$variable)]
  details <- transform(
    md$details, typeStart = type, typeEnd = type, dummyVariable = "N/A",
    numValidCat = "N/A", catLabel = "", catLabelLong = "", units = "N/A", notes = ""
  )
  # recodeflow is not a declared dependency, so it is not called with `::`.
  rec_with_table <- getExportedValue("recodeflow", "rec_with_table")
  suppressMessages(rec_with_table(data, variables, database_name = database, variable_details = details))
}

test_that("rec_with_table() finds every source variable and reads the right codes", {
  skip_without_recodeflow()
  md <- source_metadata()
  md$variables <- md$variables[1:2, ]
  md$details <- md$details[1:4, ]
  md$details$recStart[1:2] <- c("6", "9")
  md$details$variableStart <- rep(md$variables$variableStart, each = 2)
  data <- suppressMessages(generate_source(md, "cycle2"))
  expect_no_warning(recoded <- recode(data, md, "cycle2"))
  expect_identical(as.character(recoded$smoker), ifelse(data$SMKC_1 == 6, "1", "2"))
  expect_equal(as.numeric(recoded$weight), data$WGT)
})

test_that("rec_with_table() recodes a shared source correctly for each variable", {
  skip_without_recodeflow()
  md <- shared_metadata()
  data <- suppressMessages(create_mock_data("cycle1", md$variables, md$details, n = 500, seed = 1, column_names = "source"))
  recoded <- recode(data, md, "cycle1")
  age <- data$AGE_FIRST
  missing <- age >= 997
  expect_gt(sum(missing), 0)
  expect_equal(as.numeric(recoded$years)[!missing], age[!missing])
  expect_true(all(is.na(as.numeric(recoded$years)[missing])))
  expect_identical(
    as.character(recoded$group),
    ifelse(missing, "NA(b)", ifelse(age < 6, "1", ifelse(age < 11, "2", "3")))
  )
})
