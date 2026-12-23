# Survival dates drawn from a risk supplied for each person (#73).

risk_spec <- function(...) {
  mock_spec(
    mock_spec_date("interview", range = as.Date(c("2005-01-01", "2005-12-31"))),
    mock_spec_survival("death", anchor = "interview", risk = "risk_5y", risk_period = 1826, ...)
  )
}

people <- function(n, risk, day = "2005-06-01") {
  data.frame(interview = rep(as.Date(day), n), risk_5y = risk)
}

test_that("the share with an event within the period matches the risk supplied", {
  n <- 100000
  for (risk in c(0.02, 0.3, 0.9)) {
    out <- generate_survival_dates(people(n, risk), risk_spec(), seed = 1)
    within <- !is.na(out$death) & as.numeric(out$death - out$interview) < 1826
    expect_lt(abs(mean(within) - risk), 4 * sqrt(risk * (1 - risk) / n))
  }
})

test_that("each person's own risk is used, and a risk of zero never has an event", {
  d <- people(40000, rep(c(0, 0.5), each = 20000))
  out <- generate_survival_dates(d, risk_spec(), seed = 2)
  within <- !is.na(out$death) & as.numeric(out$death - out$interview) < 1826
  expect_equal(sum(!is.na(out$death[1:20000])), 0)
  expect_equal(mean(within[20001:40000]), 0.5, tolerance = 0.03)
})

test_that("a Cox model recovers the coefficients behind the risks", {
  skip_if_not_installed("survival")
  set.seed(3)
  n <- 60000
  x <- data.frame(a = rnorm(n), b = rbinom(n, 1, 0.3))
  beta <- c(a = 0.5, b = -0.7)
  d <- people(n, 1 - exp(-0.08 * exp(beta[["a"]] * x$a + beta[["b"]] * x$b)))
  out <- generate_survival_dates(d, risk_spec(), seed = 4)
  days <- as.numeric(out$death - out$interview)
  status <- as.numeric(!is.na(days) & days < 1826)
  time <- ifelse(status == 1, days + 0.5, 1826)
  fit <- survival::coxph(survival::Surv(time, status) ~ a + b, data = cbind(x, time, status))
  z <- (stats::coef(fit) - beta) / sqrt(diag(stats::vcov(fit)))
  expect_true(all(abs(z) < 3.5))
})

test_that("a rate ratio raises the rate in the group it names", {
  n <- 100000
  d <- people(n, 0.1)
  d$error <- rep(c(1, 1.3), each = n / 2)
  out <- generate_survival_dates(d, risk_spec(rate_ratio = "error"), seed = 5)
  within <- !is.na(out$death) & as.numeric(out$death - out$interview) < 1826
  expect_equal(mean(within[1:(n / 2)]), 0.1, tolerance = 0.04)
  expect_equal(mean(within[(n / 2 + 1):n]), 1 - 0.9^1.3, tolerance = 0.04)
})

test_that("events after the end date are not observed", {
  d <- people(20000, 0.9)
  open <- generate_survival_dates(d, risk_spec(), seed = 6)
  closed <- generate_survival_dates(d, risk_spec(end_date = as.Date("2007-12-31")), seed = 6)
  late <- !is.na(open$death) & open$death > as.Date("2007-12-31")
  expect_gt(sum(late), 0)
  expect_true(all(is.na(closed$death[late])))
  expect_identical(closed$death[!late], open$death[!late])
})

test_that("the same seed gives the same dates and leaves other columns alone", {
  d <- people(500, 0.4)
  first <- generate_survival_dates(d, risk_spec(), seed = 7)
  expect_identical(first, generate_survival_dates(d, risk_spec(), seed = 7))
  expect_identical(first[names(d)], d)
  expect_false(identical(first, generate_survival_dates(d, risk_spec(), seed = 8)))
})

test_that("a person without an interview date has no death date", {
  d <- people(200, 0.9)
  d$interview[1:50] <- NA
  expect_true(all(is.na(generate_survival_dates(d, risk_spec(), seed = 1)$death[1:50])))
})

test_that("risks that cannot be used stop with the column and the number of rows", {
  bad <- function(risk) generate_survival_dates(people(length(risk), risk), risk_spec(), seed = 1)
  expect_error(bad(c(0.1, NA)), "risk_5y.*1 row.*missing")
  expect_error(bad(c(0.1, 1)), "risk_5y.*1 row.*below 1")
  expect_error(bad(c(-0.1, 1.2, 0.3)), "risk_5y.*2 rows")
  expect_error(bad(c("0.1", "0.2")), "risk_5y.*number")
  expect_error(generate_survival_dates(people(3, 0.1)["interview"], risk_spec(), seed = 1), "risk_5y")
  d <- people(3, 0.1)
  d$error <- c(1, 0, -1)
  expect_error(generate_survival_dates(d, risk_spec(rate_ratio = "error"), seed = 1), "error.*2 rows")
  # Values from a person's row stay out of the message.
  text <- tryCatch(bad(c(0.1, 1.73519)), error = conditionMessage)
  expect_no_match(text, "73519")
})

test_that("a specification must choose a risk or a window, and be complete", {
  problems <- function(...) {
    spec <- mock_spec(
      mock_spec_date("interview", range = as.Date(c("2005-01-01", "2005-12-31"))),
      mock_spec_survival("death", anchor = "interview", ...), validate = FALSE)
    paste(validate_mock_spec(spec, strict = FALSE)$errors, collapse = " ")
  }
  expect_match(problems(risk = "r"), "risk_period")
  expect_match(problems(risk = "r", risk_period = -1), "risk_period")
  expect_match(problems(risk = "r", risk_period = 5, event_prop = 0.2), "event_prop")
  expect_match(problems(risk = "r", risk_period = 5, distribution = "gompertz"), "distribution")
  expect_match(problems(risk_period = 5, followup_min = 0, followup_max = 5, event_prop = 1), "risk")
  expect_match(problems(rate_ratio = "x", followup_min = 0, followup_max = 5, event_prop = 1), "risk")
  expect_match(problems(risk = "r", risk_period = 5, end_date = "2017"), "end_date")
  expect_match(problems(), "followup_min")
  expect_identical(problems(risk = "r", risk_period = 5, end_date = as.Date("2017-12-31")), "")
})

test_that("an end date also applies to dates drawn within a window", {
  spec <- mock_spec(
    mock_spec_date("interview", range = as.Date(c("2005-01-01", "2005-12-31"))),
    mock_spec_survival("death", anchor = "interview", followup_min = 0, followup_max = 3650,
      event_prop = 1, end_date = as.Date("2010-12-31"))
  )
  out <- generate_survival_dates(people(2000, 0.1), spec, seed = 1)
  expect_true(anyNA(out$death))
  expect_lte(max(out$death, na.rm = TRUE), as.Date("2010-12-31"))
})

test_that("the risk period is a whole number of days, and the anchor's day is day zero", {
  one <- function(period) {
    mock_spec(
      mock_spec_date("interview", range = as.Date(c("2005-01-01", "2005-12-31"))),
      mock_spec_survival("death", anchor = "interview", risk = "risk_5y", risk_period = period)
    )
  }
  expect_error(one(1.5), "risk_period.*whole number")
  expect_error(one(5 * 365.25), "risk_period.*whole number")
  n <- 100000
  for (period in c(1, 2)) {
    out <- generate_survival_dates(people(n, 0.5), one(period), seed = 1)
    day <- as.numeric(out$death - out$interview)
    expect_lt(abs(mean(!is.na(day) & day < period) - 0.5), 4 * sqrt(0.25 / n))
  }
})
