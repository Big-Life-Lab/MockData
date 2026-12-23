# Category ranges such as "[3,5]" become separate codes, so that no generated
# value is the text of a range (#68).

category_metadata <- function(rec_start, rec_end = seq_along(rec_start), ...) {
  list(
    variables = data.frame(
      variable = "a", variableType = "Categorical", rType = "factor",
      role = "enabled", stringsAsFactors = FALSE
    ),
    details = data.frame(
      variable = "a", recStart = rec_start, recEnd = as.character(rec_end), ...,
      stringsAsFactors = FALSE
    )
  )
}

category_spec <- function(...) {
  md <- category_metadata(...)
  mock_spec_from_recodeflow(md$variables, md$details)$variables$a
}

test_that("a whole-number range becomes its codes and shares its proportion", {
  a <- category_spec(c("1", "2", "[3,5]"), proportion = c(0.4, 0.3, 0.3))
  expect_equal(a$levels, c("1", "2", "3", "4", "5"))
  expect_equal(a$proportions, c(0.4, 0.3, 0.1, 0.1, 0.1))
})

test_that("open ends are left out", {
  expect_equal(category_spec(c("[3,6)", "[6,8)", "(8,10]"))$levels, c("3", "4", "5", "6", "7", "9", "10"))
})

test_that("decimal ranges use the precision written", {
  expect_equal(category_spec(c("[0,0.3)", "[0.3,0.5]"))$levels, c("0", "0.1", "0.2", "0.3", "0.4", "0.5"))
})

test_that("a range with very many codes gives a limited number, all inside it", {
  levels <- as.numeric(category_spec(c("[-0.00566,0.02152)", "[0.02152,0.0487]"))$levels)
  expect_lte(length(levels), 200)
  expect_true(all(levels >= -0.00566 & levels <= 0.0487))
  expect_equal(min(levels), -0.00566)
  expect_equal(max(levels), 0.0487)
})

test_that("an unbounded range gives codes at its finite end", {
  levels <- as.numeric(category_spec(c("[0,3)", "[3,inf)"))$levels)
  expect_true(all(is.finite(levels)))
  expect_true(3 %in% levels)
})

test_that("a missing code inside a category range is not drawn as a valid code", {
  a <- category_spec(c("[1,9]", "7"), c("1", "NA::a"), proportion = c(0.9, 0.1))
  expect_false("7" %in% a$levels)
  expect_equal(a$missing_codes, "7")
})

test_that("a missing code is recognised however its number is written", {
  for (code in c("2", "2.0", "02")) {
    a <- category_spec(c("[1,3]", code), c("1", "NA::b"), proportion = c(0.9, 0.1))
    expect_equal(a$levels, c("1", "3"))
  }
  # With codes that are not all numbers, "02" and "2" are different text.
  a <- category_spec(c("[1,3]", "A", "02"), c("1", "2", "NA::b"))
  expect_equal(a$levels, c("1", "2", "3", "A"))
})

test_that("a code listed twice is one level with the combined proportion", {
  a <- category_spec(c("1", "[1,2]"), proportion = c(0.5, 0.5))
  expect_equal(a$levels, c("1", "2"))
  expect_equal(a$proportions, c(0.75, 0.25))
})

test_that("an integer category uses whole numbers inside its range, or stops", {
  integer_spec <- function(rec_start) {
    md <- category_metadata(rec_start)
    md$variables$rType <- "integer"
    mock_spec_from_recodeflow(md$variables, md$details)$variables$a
  }
  expect_equal(integer_spec(c("[0.5,2.5)", "(2.5,4)"))$levels, c("1", "2", "3"))
  expect_error(integer_spec("(3,4)"), "'a'.*'\\(3,4\\)'.*no whole number")
  expect_error(integer_spec("[0.2,0.8]"), "no whole number")
})

test_that("whole numbers are found at the open, decimal and unbounded ends of a range", {
  expect_equal(.category_range_codes("[1.5,inf)", TRUE), "2")
  expect_equal(.category_range_codes("(2,inf)", TRUE), "3")
  expect_equal(.category_range_codes("(-inf,1.8]", TRUE), "1")
  expect_equal(.category_range_codes("(-inf,1)", TRUE), "0")
  expect_equal(.category_range_codes("(0,101)", TRUE), as.character(1:100))
  expect_equal(.category_range_codes("(0,101)"), as.character(1:100))
})

test_that("whole numbers just outside a decimal end are not used", {
  expect_equal(.category_range_codes("[0.000001,0.999999]", TRUE), character(0))
  expect_equal(.category_range_codes("[1.0000001,2.9999999]", TRUE), "2")
  expect_equal(.category_range_codes("(-0.0000001,1.0000001)", TRUE), c("0", "1"))
})

test_that("large codes are written in full", {
  expect_equal(.category_range_codes("[99999,100001]"), c("99999", "100000", "100001"))
})

test_that("every code is inside its range, however the range is written", {
  ends <- c("0", "0.000001", "0.07", "0.29", "0.57", "1", "1.1", "1.9999999", "2.3", "4.35", "101")
  for (low in ends) for (high in ends) for (left in c("[", "(")) for (right in c("]", ")")) for (whole in c(TRUE, FALSE)) {
    a <- as.numeric(low)
    b <- as.numeric(high)
    codes <- as.numeric(.category_range_codes(paste0(left, low, ",", high, right), whole))
    inside <- (if (left == "[") codes >= a else codes > a) & (if (right == "]") codes <= b else codes < b)
    if (!all(inside)) fail(paste0(left, low, ",", high, right, " gave ", codes[!inside][1]))
    if (whole) {
      every <- seq(0, 101)
      every <- every[(if (left == "[") every >= a else every > a) & (if (right == "]") every <= b else every < b)]
      if (length(every) <= 100 && !setequal(codes, every)) fail(paste0(left, low, ",", high, right, " is missing codes"))
    }
  }
  succeed()
})

test_that("a category range without values stops", {
  expect_error(category_spec("(3,3)"), "'a'.*'\\(3,3\\)'.*no values")
  expect_error(category_spec("[5,3]"), "no values")
})

test_that("a category whose codes are all missing codes stops", {
  expect_error(
    category_spec(c("[1,2]", "[7,9]", "[7,9]"), c("1", "2", "NA::b")),
    "'a'.*'\\[7,9\\]'.*missing codes"
  )
})
