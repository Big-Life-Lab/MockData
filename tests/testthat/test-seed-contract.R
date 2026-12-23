# tests/testthat/test-seed-contract.R
# Contract pinned by ADR development/adr/v05-seed-contract.md (#38).

test_that("distinct stages yield distinct, reproducible streams from one seed", {
  draw <- function(stage) MockData:::.with_mock_seed(1L, runif(5), stage = stage)
  expect_false(identical(draw("baseline"), draw("postprocess")))
  expect_identical(draw("baseline"), draw("baseline"))
})

test_that("seeded generation leaves the caller's RNG state and kind untouched", {
  set.seed(999)
  before_state <- .Random.seed
  before_kind <- RNGkind()
  spec <- mock_continuous("age", range = c(18, 80))
  generate_mock_data_native(spec, n = 50, seed = 42)
  expect_identical(.Random.seed, before_state)
  expect_identical(RNGkind(), before_kind)
})

test_that("same seed and spec give identical native output", {
  spec <- mock_continuous("age", range = c(18, 80))
  expect_identical(
    generate_mock_data_native(spec, n = 100, seed = 7),
    generate_mock_data_native(spec, n = 100, seed = 7)
  )
})

test_that("native output is independent of the caller's ambient RNGkind", {
  spec <- mock_continuous("age", range = c(18, 80))
  old <- RNGkind()
  on.exit(RNGkind(kind = old[1], normal.kind = old[2], sample.kind = old[3]), add = TRUE)
  RNGkind("Mersenne-Twister")
  a <- generate_mock_data_native(spec, n = 100, seed = 7)
  suppressWarnings({
    RNGkind("Marsaglia-Multicarry")
    b <- generate_mock_data_native(spec, n = 100, seed = 7)
  })
  expect_identical(a, b)
})

test_that("legacy path (validate = FALSE) leaves the caller's RNG untouched", {
  vars <- system.file("extdata", "minimal-example", "variables.csv", package = "MockData")
  dets <- system.file("extdata", "minimal-example", "variable_details.csv", package = "MockData")
  if (!nzchar(vars) || !nzchar(dets)) skip("minimal-example fixtures not installed")
  variables <- read.csv(vars, stringsAsFactors = FALSE, check.names = FALSE)
  variable_details <- read.csv(dets, stringsAsFactors = FALSE, check.names = FALSE)
  # Survival dates (anchor set) are generated only by the v0.4 pipeline
  # (ADR v05-survival-dates D10); this test exercises the legacy path.
  variables <- variables[variables$anchor == "", ]

  set.seed(123)
  before <- .Random.seed
  suppressWarnings(suppressMessages(
    create_mock_data("minimal-example", variables, variable_details,
                     n = 20, seed = 42, validate = FALSE)
  ))
  expect_identical(.Random.seed, before)
})

test_that("legacy path is reproducible for a given seed", {
  vars <- system.file("extdata", "minimal-example", "variables.csv", package = "MockData")
  dets <- system.file("extdata", "minimal-example", "variable_details.csv", package = "MockData")
  if (!nzchar(vars) || !nzchar(dets)) skip("minimal-example fixtures not installed")
  variables <- read.csv(vars, stringsAsFactors = FALSE, check.names = FALSE)
  variable_details <- read.csv(dets, stringsAsFactors = FALSE, check.names = FALSE)
  # Survival dates (anchor set) are generated only by the v0.4 pipeline
  # (ADR v05-survival-dates D10); this test exercises the legacy path.
  variables <- variables[variables$anchor == "", ]
  a <- suppressWarnings(suppressMessages(
    create_mock_data("minimal-example", variables, variable_details, n = 20, seed = 42, validate = FALSE)))
  b <- suppressWarnings(suppressMessages(
    create_mock_data("minimal-example", variables, variable_details, n = 20, seed = 42, validate = FALSE)))
  expect_identical(a, b)
})

test_that("full orchestrated pipeline is reproducible for a given seed", {
  vars <- system.file("extdata", "minimal-example", "variables.csv", package = "MockData")
  dets <- system.file("extdata", "minimal-example", "variable_details.csv", package = "MockData")
  if (!nzchar(vars) || !nzchar(dets)) skip("minimal-example fixtures not installed")
  variables <- read.csv(vars, stringsAsFactors = FALSE, check.names = FALSE)
  variable_details <- read.csv(dets, stringsAsFactors = FALSE, check.names = FALSE)
  a <- suppressWarnings(suppressMessages(
    create_mock_data("minimal-example", variables, variable_details, n = 50, seed = 1)))
  b <- suppressWarnings(suppressMessages(
    create_mock_data("minimal-example", variables, variable_details, n = 50, seed = 1)))
  expect_identical(a, b)
})

test_that("native output is independent of ambient normal.kind and sample.kind", {
  spec <- mock_spec(
    mock_spec_continuous("y", range = c(0, 100), distribution = "normal", mean = 50, sd = 10),
    mock_spec_categorical("g", levels = c("a", "b", "c"))
  )
  old <- RNGkind()
  on.exit(RNGkind(kind = old[1], normal.kind = old[2], sample.kind = old[3]), add = TRUE)
  RNGkind(normal.kind = "Inversion", sample.kind = "Rejection")
  a <- generate_mock_data_native(spec, n = 200, seed = 7)
  suppressWarnings({
    RNGkind(normal.kind = "Box-Muller", sample.kind = "Rounding")
    b <- generate_mock_data_native(spec, n = 200, seed = 7)
  })
  expect_identical(a, b)
})

test_that("stage indices are frozen (renumbering would shift seeded output)", {
  expect_identical(
    MockData:::.MOCK_STAGES,
    c(baseline = 0L, postprocess = 1L, formula = 2L, correlate = 3L, survival = 4L,
      within_group = 5L)
  )
})

test_that("postprocess stage output is pinned (catches a stage-index shift)", {
  spec <- mock_continuous(
    "age", range = c(18, 80),
    missing_codes = -99, missing_proportions = 0.3
  )
  baseline <- generate_mock_data_native(spec, n = 5, seed = 20260706)
  pp <- postprocess_mock_data(baseline, spec, seed = 20260706)
  # Reference captured under the v0.5 L'Ecuyer-CMRG contract, postprocess
  # sub-stream (index 1). If this breaks, the postprocess stream shifted
  # (e.g. a stage was inserted before it) or generation changed - treat as a
  # deliberate, NEWS-documented break, not a silent one.
  expect_equal(
    pp$age,
    c(-99, 22.2337325980459, -99, 50.837302129287, 46.4571529769078),
    tolerance = 1e-8
  )
})

test_that("pinned reference values catch the next accidental RNG change", {
  spec <- mock_continuous("x", range = c(0, 1))
  got <- generate_mock_data_native(spec, n = 3, seed = 20260706)$x
  # Reference values captured under the v0.5 L'Ecuyer-CMRG contract. If this
  # breaks, seeded output changed — treat as a deliberate, NEWS-documented break,
  # not a silent one.
  expect_equal(
    got,
    c(0.626896562612263, 0.068286009645902, 0.426707671898230),
    tolerance = 1e-8
  )
})

test_that("survival stage output is pinned (catches a stage-index shift)", {
  spec <- mock_spec(
    mock_spec_date("entry", range = as.Date(c("2001-01-01", "2001-12-31"))),
    mock_spec_survival("event", anchor = "entry", followup_min = 0,
                       followup_max = 1000, event_prop = 0.5)
  )
  baseline <- generate_mock_data_native(spec, n = 6, seed = 20260924)
  got <- generate_survival_dates(baseline, spec, seed = 20260924)
  # Reference computed independently on 2026-09-24 by emulating
  # .with_mock_seed() for sub-stream index 4, not captured from this code.
  # If this breaks, the survival stream shifted or the port changed: treat as
  # a deliberate, NEWS-documented break, not a silent one.
  expect_identical(
    as.character(baseline$entry),
    c("2001-07-25", "2001-05-26", "2001-09-10", "2001-11-16", "2001-09-06", "2001-09-03")
  )
  expect_identical(
    as.character(got$event),
    c(NA, "2003-12-02", NA, "2002-04-18", NA, "2003-10-29")
  )
})
