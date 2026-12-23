# Detailed values drawn within a group recorded in the data (#74).

ages <- data.frame(code = c(6, 7, 16), low = c(30, 35, 80), high = c(34, 39, 85))
people <- function(n = 3000) data.frame(id = seq_len(n), age_group = rep(c(6, 7, 16), length.out = n))

test_that("every value falls in the person's group and other columns are unchanged", {
  d <- people()
  out <- draw_within_group(d, "age_group", "age", ages, seed = 1)
  expect_identical(out[names(d)], d)
  row <- match(out$age_group, ages$code)
  expect_true(all(out$age >= ages$low[row] & out$age <= ages$high[row]))
  expect_true(all(out$age == round(out$age)))
  # Grouping again gives the original data
  expect_identical(ages$code[findInterval(out$age, ages$low)], d$age_group)
  expect_setequal(out$age[out$age_group == 6], 30:34)
})

test_that("without weights each whole number is equally likely", {
  out <- draw_within_group(people(150000), "age_group", "age", ages, seed = 1)
  share <- prop.table(table(out$age[out$age_group == 6]))
  expect_true(all(abs(share - 0.2) < 4 * sqrt(0.2 * 0.8 / 50000)))
})

test_that("weights set the shares and may depend on other columns", {
  n <- 100000
  d <- data.frame(marital = 3, sex = rep(1:2, each = n / 2))
  w <- data.frame(code = 3, value = rep(3:5, 2), sex = rep(1:2, each = 3), weight = c(20, 30, 50, 6, 1, 3))
  out <- draw_within_group(d, "marital", "marital_detail", weights = w, seed = 2)
  for (s in 1:2) {
    share <- as.numeric(prop.table(table(factor(out$marital_detail[out$sex == s], 3:5))))
    expected <- w$weight[w$sex == s] / sum(w$weight[w$sex == s])
    expect_true(all(abs(share - expected) < 4 * sqrt(expected * (1 - expected) / (n / 2))))
  }
})

test_that("weights and ranges can be used together, and a zero weight is never drawn", {
  w <- data.frame(code = 16, value = 80:85, weight = c(3, 2, 2, 1, 1, 0))
  out <- draw_within_group(people(), "age_group", "age", ages, weights = w, seed = 1)
  expect_setequal(out$age[out$age_group == 16], 80:84)
  expect_setequal(out$age[out$age_group == 6], 30:34)
})

test_that("a group with one value gives that value", {
  one <- data.frame(code = 1, low = 7, high = 7)
  expect_equal(draw_within_group(data.frame(g = c(1, 1)), "g", "x", one, seed = 1)$x, c(7, 7))
  w <- data.frame(code = 1, value = 7, weight = 2)
  expect_equal(draw_within_group(data.frame(g = c(1, 1)), "g", "x", weights = w, seed = 1)$x, c(7, 7))
})

test_that("missing codes pass through as told, and other codes stop", {
  d <- data.frame(age_group = c(6, NA, 96, 99))
  out <- draw_within_group(d, "age_group", "age", ages, missing_codes = c("96" = 996, "99" = 999), seed = 1)
  expect_equal(out$age[2:4], c(NA, 996, 999))
  expect_error(draw_within_group(d, "age_group", "age", ages, seed = 1), "96, 99.*missing_codes")
})

test_that("codes match whether they are stored as numbers, text or factors", {
  number <- draw_within_group(people(300), "age_group", "age", ages, seed = 1)$age
  for (as in list(as.character, factor, as.integer)) {
    d <- transform(people(300), age_group = as(age_group))
    expect_equal(draw_within_group(d, "age_group", "age", ages, seed = 1)$age, number)
  }
})

test_that("values can be text", {
  w <- data.frame(code = 3, value = c("widowed", "divorced"), weight = 1)
  out <- draw_within_group(data.frame(g = rep(3, 50)), "g", "x", weights = w, seed = 1)
  expect_setequal(out$x, c("widowed", "divorced"))
})

test_that("the same seed repeats a draw, and variables with one seed are unrelated", {
  d <- transform(people(20000), age_group = 6, other = 6)
  a <- draw_within_group(d, "age_group", "a", ages, seed = 5)
  expect_identical(a, draw_within_group(d, "age_group", "a", ages, seed = 5))
  b <- draw_within_group(a, "other", "b", ages, seed = 5)
  expect_lt(abs(cor(b$a, b$b)), 0.03)
  # One person's value does not depend on who else is in the data
  expect_identical(draw_within_group(d[1:100, ], "age_group", "a", ages, seed = 5)$a, a$a[1:100])
  set.seed(1); before <- .Random.seed
  draw_within_group(d, "age_group", "a", ages, seed = 5)
  expect_identical(.Random.seed, before)
})

test_that("an open-ended group needs weights", {
  open <- transform(ages, high = c(34, 39, NA))
  expect_error(draw_within_group(people(), "age_group", "age", open, seed = 1), "16.*highest.*weights")
  w <- data.frame(code = 16, value = 80:95, weight = 16:1)
  expect_no_error(draw_within_group(people(), "age_group", "age", open, weights = w, seed = 1))
})

test_that("tables that cannot be used stop with the reason", {
  d <- people(30)
  draw <- function(ranges = NULL, weights = NULL, ...) draw_within_group(d, "age_group", "age", ranges, weights, ..., seed = 1)
  expect_error(draw(), "ranges or weights")
  expect_error(draw(ages["code"]), "low, high")
  expect_error(draw(transform(ages, high = c(29, 39, 85))), "6.*lowest value is above")
  expect_error(draw(transform(ages, low = c(30.5, 35, 80))), "6.*whole number")
  expect_error(draw(rbind(ages, ages[1, ])), "6.*more than one row")
  w <- data.frame(code = 16, value = 80:81, weight = c(1, 1))
  expect_error(draw(ages, w[c("code", "value")]), "weight")
  expect_error(draw(ages, transform(w, weight = c(-1, 1))), "weight.*0 or more")
  expect_error(draw(ages, transform(w, weight = 0)), "16.*above 0")
  expect_error(draw(ages, transform(w, value = 90:91)), "16.*outside")
  expect_error(draw(ages, rbind(w, w)), "16.*more than once")
  expect_error(draw(ages, transform(w, value = as.Date(value))), "numbers or text")
  expect_error(draw(ages, transform(w, sex = 1)), "sex.*not in the data")
  expect_error(draw_within_group(d, "nope", "age", ages), "nope")
  expect_error(draw_within_group(d, "age_group", "id", ages), "already")
  expect_error(draw_within_group(as.list(d), "age_group", "age", ages), "data frame")
})

test_that("weights that leave out some people stop", {
  d <- data.frame(g = 1, sex = c(1, 2, 2))
  w <- data.frame(code = 1, value = 1:2, sex = 1, weight = 1)
  expect_error(draw_within_group(d, "g", "x", weights = w, seed = 1), "2 rows.*sex")
})

test_that("an empty data frame gives an empty column", {
  out <- draw_within_group(people()[0, ], "age_group", "age", ages, seed = 1)
  expect_equal(nrow(out), 0)
  expect_true("age" %in% names(out))
})

test_that("text cannot get around a numeric range", {
  d <- data.frame(g = 1)
  r <- data.frame(code = 1, low = 1, high = 10)
  for (value in list("42", "7", factor("7"))) {
    w <- data.frame(code = 1, value = value, weight = 1)
    expect_error(draw_within_group(d, "g", "age", r, weights = w, seed = 1), "Group 1 .*range.*numbers")
  }
  # A group without a range may still be split into text categories.
  w <- data.frame(code = 1, value = "separated", weight = 1)
  expect_equal(draw_within_group(d, "g", "marital", weights = w, seed = 1)$marital, "separated")
  expect_equal(draw_within_group(d, "g", "marital", r[0, ], weights = w, seed = 1)$marital, "separated")
})

test_that("similar names give unrelated draws", {
  d <- data.frame(g = rep(1, 10000))
  r <- data.frame(code = 1, low = 1, high = 10)
  draw <- function(name) draw_within_group(d, "g", name, r, seed = 1)[[name]]
  expect_lt(abs(cor(draw("Aa"), draw("BB"))), 0.05)
  names <- c(outer(c(letters, LETTERS), c(letters, LETTERS, 0:9), paste0))
  names <- c(names, paste0("var_", 1:5000), paste0(names, "_1"))
  seeds <- vapply(names, function(name) .seed_for(1, name), numeric(1))
  expect_equal(anyDuplicated(seeds), 0)
  expect_true(all(seeds == floor(seeds) & seeds >= 0 & seeds < 2147483647))
})
