# MockData (development version)

## New features

- `create_mock_data()` gains `column_names`. Use `column_names = "source"` to
  name columns after the source variables in `variableStart`, so that
  `recodeflow::rec_with_table()` can recode the mock data. Numeric codes are
  returned as numbers and not as factors. When variables share a source, the
  values come from the one that covers the most of the codes they list. A
  warning names any variable that cannot read some of the values, and any
  worksheet rows that the column never reaches. It is an error if two of them
  have no valid values in common. The default is `"harmonized"`.
  (#67)
- `create_mock_data()` and `mock_spec_from_recodeflow()` now try every variable
  before stopping. One error lists all the variables that cannot be generated,
  with the reason for each. They used to stop at the first. The error has class
  `mockdata_problems` and carries the list as a data frame. (#72)
- `create_mock_data()` gains `on_problem`. Use `on_problem = "skip"` to leave out
  variables that cannot be generated, with one warning that names each of them.
  The default, `"stop"`, stops with the full list.
- `create_mock_data()` gives its warnings once, at the end of the run, with
  variables that share a problem on one line.
- Warnings and errors from a formula name the variable that they belong to.
- New `mock_data_problems()` lists the problems from a run as a data frame. Each
  has a fixed identifier in the `id` column, such as `range_unreadable`, so that
  code can count or select problems without reading the messages.
- `create_mock_data()` gains `log_file`, the path of an optional run file. It
  records the settings, seed, package versions, worksheet checksums and problems.
- `mock_spec_survival()` gains `risk`, the name of a column that holds each person's
  risk of the event within `risk_period` whole days. The dates then follow a known model,
  so you can check that your code recovers it. `rate_ratio` plants a known error in
  a group, and `end_date` ends observation for everyone. Survival dates drawn
  within a window can use `end_date` too. These settings are not yet read from
  worksheets. (#73)
- New `draw_within_group()` adds a detailed value that agrees with a group already
  in the data, such as an age within "30 to 34". Values can be equally likely or
  follow weights, which may depend on other columns. (#74)
- `create_mock_data()` and `mock_spec_from_recodeflow()` gain `missing_share`, the
  share of missing codes for variables without a `proportion` of their own. It
  follows the same rule for every type of variable. The default output has not
  changed. (#71)
- Garbage settings are checked before any data are generated: the proportions,
  alone and together, whether the range can be read and is in order, and whether
  it holds a value that suits the variable. Direct `mock_spec()` calls are
  checked too. A negative proportion without a range used to be ignored and is
  now an error. (#72)
- An `rType` that the variable cannot have, and categories that do not suit it,
  are also found before any data are generated. (#72)

## Bug fixes

- Garbage values for whole numbers and dates stay inside a range with open ends.
  `[200,300)` could give 300. Seeded garbage values may change for such ranges.
- Category ranges, such as `[3,5]` or `[3,6)`, now give separate codes. The text
  of the range used to be written into the data. Seeded values change for
  variables with such ranges. A range with no codes inside it, such as `(3,3)`,
  is now an error. (#68)
- Missing-code ranges with decimals, such as `[999.97,999.99]`, now expand to
  their individual codes. They used to stop generation of the whole dataset.
  On a variable with `rType = "integer"` they are still an error, because the
  codes would be rounded. (#69)
- A variable that is derived in one database but not in another is now generated
  where it is not derived. It used to be excluded everywhere. (#70)
- An R missing value can be used as a missing code of any type, as in
  `missing_codes = NA`. The text `"NA"` is still an error for a number.
- Only the variables that need each other are reported as a dependency cycle, and
  separate cycles are listed separately. Variables that wait for a cycle have the
  new identifier `dependency_blocked`.
- Unknown inputs, forbidden functions and cycles in formulas are all reported together.
  They used to stop at the first.
- Garbage values for whole numbers are now equally likely across the range. The
  two ends used to come up half as often. Seeded garbage values change.
- If the run file cannot be written at the end of a run, the error keeps the
  records of the problems found.

# MockData 0.5.0 (2026-09-27)

## Breaking changes

- Seeded output changed once for the RNG-stream mechanism in this release.
  Within the `create_mock_data()` pipeline (`generate_mock_data_native()`,
  `generate_mock_data_simstudy()`, `postprocess_mock_data()`), MockData now
  derives all randomness from independent L'Ecuyer-CMRG sub-streams (one per
  generation stage) seeded from the single public `seed`, replacing the
  previous Mersenne-Twister `seed` / `seed + 1` scheme. The standalone
  `create_*` helpers (`create_cat_var()`, `create_con_var()`,
  `create_date_var()`, `create_survival_dates()`,
  `create_wide_survival_data()`, `sample_with_proportions()`,
  `make_garbage()`, `apply_garbage()`) called directly are unaffected and
  still seed a single Mersenne-Twister stream per call. For a given seed
  **and package version** pipeline output is reproducible and independent of
  the session's ambient `RNGkind()`; it is not comparable across the v0.4 →
  v0.5 boundary. For seeded calls, generation no longer alters the caller's
  RNG state (previously the legacy `validate = FALSE` path reset it). (#38)

  **Migrating:** if your tests pin values from seeded v0.4 runs of
  `create_mock_data()` or the `mock_spec` pipeline, regenerate those expected
  values once under v0.5 and pin them again. The same seed keeps giving
  identical output within this version. Standalone `create_*` calls need no
  change.

- Migration: add `anchor` (and `censored_by` where a competing risk applies)
  to each survival date's row. A date with `followup_min`, `followup_max` or
  `event_prop` but no `anchor` now fails with a message naming the fix;
  previously it was silently dropped or generated as a plain calendar date.
- Missing codes and garbage are applied to survival dates after the survival
  rules. Garbage that places a date before entry is therefore kept, whereas
  the legacy engine set such dates to `NA`.
- The packaged minimal example now generates entirely through the v0.4
  pipeline, because its Gompertz survival dates no longer force the legacy
  generator. Its seeded output differs from v0.4.
- If the legacy generator is selected (`validate = FALSE`,
  `variable_details = NULL`, detail-level-only `databaseStart`, or another
  unsupported variable) on metadata that sets `anchor`, `create_mock_data()`
  stops and names the survival variables rather than dropping them.
- The same applies to formula variables. If the legacy generator is
  selected for metadata that sets `mockFormula` on an enabled variable,
  `create_mock_data()` stops and names the formula variables. Previously the
  legacy generator ignored the formula and returned unrelated random values,
  or dropped a `DerivedVar::` variable, without saying so.
- On the legacy path (`validate = FALSE` and the other legacy triggers),
  `create_mock_data()` now generates only variables whose variable-level
  `databaseStart` includes the requested database, as the v0.4 pipeline
  does. Previously it chose variables from the detail rows alone, so a
  variable listed only for another database was generated as random values,
  and a formula or survival variable belonging to another database stopped
  the run.

## New features

- Formula-derived variables (#39, Phase A). Variables can now be generated
  from algebraic expressions over other generated variables via a new
  `mockFormula` column in `variable_details` (e.g. `weight / (height^2)`),
  or the new `mock_formula()` direct API. Formulas are evaluated in
  dependency order by `evaluate_mock_formulas()`, in a restricted environment
  exposing only the generated columns and a fixed allow-list of base
  functions. `DerivedVar::`/`Func::` semantics are unchanged: derived
  variables without a `mockFormula` remain excluded from generation, and
  `Func::` dispatch is not yet supported.
- `create_mock_data()` now generates survival dates from metadata. A date
  whose `variables.csv` row sets `anchor` (its entry-date variable) is a
  survival date: `floor(n * event_prop)` rows receive a date between
  `followup_min` and `followup_max` days after the anchor, drawn from a
  uniform, exponential or Gompertz distribution, and the rest are `NA`. An
  optional `censored_by` column names a competing survival date, such as
  death, that sets this date to `NA` where it comes first. The statistics and
  rules are those of `create_wide_survival_data()`, ported exactly. New
  functions: `mock_spec_survival()` and `generate_survival_dates()`. This
  resolves the known issue, listed since v0.2.0, that survival data had to be
  generated separately.
- Derived columns, from `mockFormula` or survival dates, describe the clean
  generated values; missing codes and garbage are then applied to each column
  independently. `is.na` is added to the `mockFormula` allow-list so status
  and follow-up time can be derived. Derive both from the same observation
  window: `as.integer(!is.na(death_date))` only says a death date exists,
  not that the death was observed before censoring.
- `create_mock_data()` now accepts `n = 0`, returning a zero-row data frame
  with the full generated schema (useful for schema tests), and rejects
  fractional, negative, `NA`, and non-finite values of `n` with a clear
  message. The validation now matches `generate_mock_data_native()`.
- The native backend now supports `distribution = "exponential"` (parity with
  the legacy generator), removing a forced legacy-fallback for exponential
  metadata. When the optional simstudy backend is selected, exponential
  variables are routed to the native generator (like all non-uniform
  continuous distributions); the simstudy package itself is not involved in
  their generation. Native exponential values are truncated to the declared
  `range` by inverse-CDF sampling, rather than clipped at the range maximum
  (with a point mass at the boundary) as the legacy `rexp()` path does.

## Validation and error messages

- Calling `create_mock_data()` without `databaseStart` now fails upfront with
  a message naming the argument, instead of a raw missing-argument error.
- With `validate = TRUE` (the default), invalid distribution parameters in
  metadata — e.g. `distribution = "exponential"` without a positive `rate` —
  now stop generation with a message naming the variable and how to fix it,
  instead of warning and substituting a uniform draw. The legacy
  warn-and-substitute behaviour remains available via `validate = FALSE`.

- A `censored_by` target may not itself have `censored_by`. Chained censoring
  would report some events as observed after observation ended, so it is
  rejected in this version with a message naming the fix.

## Bug fixes

- The simstudy backend now returns a typed zero-row data frame for `n = 0`,
  identical to the native backend's output, instead of failing inside
  `simstudy::genData()` (whose `1:n` id table has two rows when `n = 0`).
  (#50)
- The v0.4 pipeline now expands range-notation missing codes such as
  `[997,999]` (the usual CCHS and CHMS pattern for don't know, refusal and
  not stated) into their individual codes, splitting the row's proportion
  equally. Previously a continuous variable with such a code failed in
  post-processing, and a categorical variable silently wrote the literal
  string `"[997,999]"` into the data. A bracketed missing code that is not
  an integer range now fails with a message naming the variable. (#58)
- The packaged minimal example corrects two metadata errors: BMI's low
  garbage range had a stray parenthesis (`[-10;15])`), and height's
  low-garbage proportion was 1.00 (every row) instead of 0.01; height's
  high-garbage range had an infinite upper bound, `(2.1;inf]`, which
  produced `NaN` values, and is now `(2.1;2.5]` (#60). With these, #58 and
  the survival dates (#40), every variable in the example generates through
  the v0.4 pipeline. Seeded output for the example changes.

## Deprecations

- `create_wide_survival_data()` is deprecated and warns once per session.

## Known issues

- Known issues found while porting, reproduced unchanged: #54 (Gompertz
  follow-up times are degenerate with the packaged parameters), #55
  (administrative censoring is drawn per person), #56 (smaller legacy
  discrepancies).

# MockData 0.4.0 (2026-06-10)

## Breaking changes

- `create_cat_var()`, `create_con_var()`, and `create_date_var()` now stop
  with the error `Variable '<name>' not found in variables metadata` when the
  requested variable is absent, instead of warning and returning `NULL`. This
  affects direct generator calls and `create_wide_survival_data()` (a
  misspelled date-variable name now errors instead of being skipped with a
  warning). `create_mock_data()` itself derives variable names from the
  `variables` metadata, so it cannot trigger this error; its `validate = FALSE`
  flag continues to convert any generator error to warn-and-skip on the legacy
  path. Duplicate `variables` rows for the same variable now produce a warning
  in the legacy `create_*` path before the first row is used (the v0.4
  `mock_spec` path already errors on duplicate names).
- `create_mock_data()` error messages for missing metadata files changed from
  `Configuration file does not exist:` / `Details file does not exist:` to
  `variables file does not exist:` / `variable_details file does not exist:`.

## New features

- Started the v0.4 production refactor around a normalized `mock_spec`
  architecture.
- Added `mock_spec()`, `mock_spec_continuous()`, `mock_spec_categorical()`,
  `mock_spec_date()`, `is_mock_spec()`, and `validate_mock_spec()`.
- Added direct specification helpers `mock_continuous()`,
  `mock_categorical()`, and `mock_date()` for simple use without
  recodeflow-style metadata tables.
- Added `mock_spec_from_recodeflow()` to adapt recodeflow-style `variables`
  and `variable_details` metadata into validated `mock_spec` objects while
  preserving role/database filtering, categorical proportions, `recEnd`
  missing-code semantics, valid ranges, garbage rules, date ranges, and
  survival/date fields.
- Added `generate_mock_data_native()` to generate baseline valid mock data from
  `mock_spec` objects with the native R backend.
- Added `postprocess_mock_data()` to apply `mock_spec` missing-code and
  garbage-value rules after baseline generation, with diagnostics that
  distinguish assigned missing/garbage rows from naturally drawn values.
- Post-processing diagnostics now protect naturally drawn missing-code
  collisions from later garbage assignment, apply garbage rules in canonical
  `low` -> `high` -> other order, and stop on repeated post-processing. This
  prevents silent diagnostic drift when a naturally drawn missing-code value
  would otherwise be overwritten by garbage assignment.
- Added `generate_mock_data_simstudy()` as a soft-gated optional backend for
  baseline categorical and uniform continuous generation when `simstudy` is
  installed, with native generation retained for MockData-specific semantics.
- The optional `simstudy` backend is kept in `Suggests`, requires
  `simstudy >= 0.8.1`, and validates categorical labels before converting
  generated values back into MockData's `mock_spec` levels.
- The optional `simstudy` backend now rejects variables named `id`, which
  conflicts with `simstudy`'s generated row identifier, and normalizes
  categorical output through an explicit label-or-index validation path.
- `create_mock_data()` now attempts the v0.4 `mock_spec` pipeline in strict
  mode for supported recodeflow metadata, while retaining the legacy `create_*`
  dispatch path for unsupported v0.4 backend features and lenient generation.
  The v0.4 path attaches `mockdata_diagnostics` and uses `seed` for baseline
  generation plus `seed + 1` for post-processing, so exact seeded output may
  differ from v0.3.x even when the public seed is unchanged. Verbose mode now
  reports whether the v0.4 or legacy path was chosen.
- Added forward-compatible specification fields: `spec_version`, `provenance`,
  and `model_hint`.
- Existing v0.3 generator APIs remain available while v0.4 internals are built.

# MockData 0.3.0

## Breaking changes

**New function API** - All generator functions now accept full metadata data frames instead of pre-filtered subsets:

```r
# Before (v0.2.x)
var_row <- variables[variables$variable == "age", ]
details_subset <- variable_details[variable_details$variable == "age", ]
result <- create_con_var(var_row, details_subset, n = 1000)

# After (v0.3.0)
result <- create_con_var(
  var = "age",
  databaseStart = "minimal-example",
  variables = variables,
  variable_details = variable_details,
  n = 1000
)
```

**Affected functions:** `create_cat_var()`, `create_con_var()`, `create_date_var()`, `create_wide_survival_data()`, `create_mock_data()`

**Deprecated:** `prop_garbage` parameter in `create_wide_survival_data()`. Use garbage parameters in metadata instead:

```r
# Old way (no longer supported)
surv <- create_wide_survival_data(..., prop_garbage = 0.03)

# New way
vars_with_garbage <- add_garbage(variables, "death_date",
  garbage_high_prop = 0.03, garbage_high_range = "[2025-01-01, 2099-12-31]")
surv <- create_wide_survival_data(..., variables = vars_with_garbage)
```

## New features

**Unified garbage generation** across all variable types (categorical, continuous, date, survival):

- `garbage_low_prop` + `garbage_low_range` for values below valid range
- `garbage_high_prop` + `garbage_high_range` for values above valid range
- New helper function `add_garbage()` for easy garbage specification
- Categorical garbage now supported (treats codes as ordinal to generate out-of-range values)

```r
# Add garbage to any variable type
vars_with_garbage <- add_garbage(variables, "smoking",
  garbage_low_prop = 0.02, garbage_low_range = "[-2, 0]")

# Pipe-friendly
vars_with_garbage <- variables %>%
  add_garbage("age", garbage_high_prop = 0.03, garbage_high_range = "[150, 200]") %>%
  add_garbage("smoking", garbage_low_prop = 0.02, garbage_low_range = "[-2, 0]")
```

**Derived variable identification:**

- `identify_derived_vars()` - Identifies derived variables using `DerivedVar::` and `Func::` patterns
- `get_raw_var_dependencies()` - Extracts raw variable dependencies
- Compatible with recodeflow patterns

## Bug fixes

- Fixed categorical garbage factor level bug - garbage values were being converted to NA during factor creation
- Fixed `recEnd` column requirement - now optional for simple configurations
- Fixed derived variable generation in `create_mock_data()` - derived variables now correctly excluded
- Fixed `create_mock_data()` error handling: strict mode is now the default, so unsupported `rType` values and generator errors stop generation instead of silently dropping columns. Use `validate = FALSE` to opt into warning-and-skip behavior.
- Fixed role matching so `disabled` no longer matches `enabled`.
- Fixed missing-code classification to use `recEnd` metadata instead of numeric-code heuristics, so valid codes such as 7, 17, and 27 are not misclassified as missing.
- Fixed `variable_details = NULL` fallback mode for categorical, continuous, and date variables.
- Fixed `rType` normalization so `date`/`Date` handling is consistent across validation, defaults, and generation.
- Added migration warnings for legacy `corrupt_*` garbage fields and recStart values, rewriting them to canonical `garbage_*` names.
- Added validation that `garbage_low_prop + garbage_high_prop` does not exceed 1, preventing silent truncation of the second garbage pass.

## Documentation

**Restructured using Divio framework:**

- Removed 6 vignettes (cchs-example, chms-example, demport-example, dates, schema-change-dates, tutorial-config-files)
- Added 2 new vignettes (tutorial-categorical-continuous, tutorial-survival-data)
- Massively expanded reference-config (2,028 lines of comprehensive metadata schema documentation)
- All vignettes updated to v0.3.0 API
- All examples now use `inst/extdata/minimal-example/` only

**Final structure (9 vignettes):**

- **Tutorials (6):** getting-started, tutorial-categorical-continuous, tutorial-dates, tutorial-survival-data, tutorial-missing-data, tutorial-garbage-data
- **How-to guides (1):** for-recodeflow-users
- **Explanation (1):** advanced-topics
- **Reference (1):** reference-config

**Metadata simplification:**

- Removed `inst/extdata/cchs/`, `inst/extdata/chms/`, `inst/extdata/demport/`
- Only `inst/extdata/minimal-example/` remains as canonical reference

## Migration guide

**Update function calls:**

1. Pass variable name as string (not pre-filtered row)
2. Pass full metadata data frames (not subsets)
3. Add `databaseStart` parameter
4. Remove manual filtering

**Update garbage specification:**

1. Remove `prop_garbage` from `create_wide_survival_data()` calls
2. Add garbage to metadata using `add_garbage()` helper

---

# MockData 0.2.0

## Major changes

### New configuration format (v0.2)

- **Breaking change**: New configuration schema with `uid`/`uid_detail` system
- Replaces v0.1 `cat`/`catLabel` columns with unified metadata structure
- Adds `rType` field for explicit R type coercion (factor, integer, double, Date)
- Adds `proportion` field for direct distribution control
- Adds date-specific fields: `date_start`, `date_end`, `distribution`

**Backward compatibility**: v0.1 format still supported via dual interface. Both formats work side-by-side.

### Date variable generation

- New `create_date_var()` function for date variables
- Multiple distribution options: uniform, gompertz, exponential
- Support for survival analysis patterns
- SAS date format parsing
- Three source formats: analysis (R Date), csv (ISO strings), sas (numeric)

### Survival analysis support

- New `create_wide_survival_data()` function for cohort studies
- Generates paired entry and event dates with guaranteed temporal ordering
- Supports censoring and multiple event distributions
- **Note**: Must be called manually (not compatible with `create_mock_data()` batch generation)

### Data quality testing (garbage data)

- New `prop_invalid` parameter across all generators
- Generates intentionally invalid data for testing validation pipelines
- Supports garbage types: `corrupt_future`, `corrupt_past`, `corrupt_range`
- Critical for testing data cleaning workflows

### Batch generation

- New `create_mock_data()` function for batch generation from CSV configuration
- New `read_mock_data_config()` and `read_mock_data_config_details()` readers
- Processes multiple variables in single call
- Fallback mode when details not provided

### Type coercion

- Explicit `rType` field controls R type conversion
- Proper factor handling with levels
- Integer vs double distinction for age/count variables
- Makes generated data match real survey data types

## New functions

- `create_date_var()` - Date variable generation
- `create_wide_survival_data()` - Paired survival dates with temporal ordering
- `create_mock_data()` - Batch generation orchestrator
- `read_mock_data_config()` - Configuration file reader
- `read_mock_data_config_details()` - Details file reader
- `determine_proportions()` - Unified proportion determination
- `import_from_recodeflow()` - Helper to adapt recodeflow metadata

## Function updates

- `create_cat_var()`: Add rType support, proportion parameter, uid-based filtering
- `create_con_var()`: Add rType support, proportion parameter for missing codes
- Consolidate helpers in `mockdata_helpers.R`, `config_helpers.R`, `scalar_helpers.R`

## Documentation

### New vignettes

- `getting-started.qmd` - Comprehensive introduction
- `tutorial-dates.qmd` - Date configuration patterns
- `tutorial-config-files.qmd` - Batch generation workflow
- `reference-config.qmd` - Complete v0.2 schema documentation
- `advanced-topics.qmd` - Technical implementation details

### Updated vignettes

- `cchs-example.qmd` - Modernized to v0.2 with inline R
- `chms-example.qmd` - Modernized to v0.2 with inline R
- `demport-example.qmd` - Modernized to v0.2 with inline R
- `dates.qmd` - Aligned with v0.2 date configuration
- All vignettes use modern inline R approach

### Metadata updates

- `mock_data_schema.yaml` - LinkML-style schema documentation (1,222 lines)
- `metadata_registry.yaml` - Document v0.2 format
- Renamed CCHS/CHMS sample files for consistency
- Updated DemPoRT metadata with v0.2 format
- Removed deprecated ICES metadata (moved to recodeflow)

## Package infrastructure

- Added `_pkgdown.yml` for documentation website
- Updated NAMESPACE with new imports (stats::rexp, utils::read.csv, etc.)
- Updated DESCRIPTION with new dependencies

## Breaking changes

**Configuration format changes:**

- Variable details now require `uid` and `uid_detail` columns
- `rType` field required for proper type coercion
- New date fields: `date_start`, `date_end`, `distribution`

**Migration path:**

- v0.1 format still works (backward compatibility maintained)
- Dual interface auto-detects format based on parameters
- v0.2 recommended for new projects

**File changes:**

- Renamed `R/mockdata-helpers.R` → `R/mockdata_helpers.R`
- ICES metadata removed (maintained in recodeflow package)

## Bug fixes

- Fixed 'else' handling in `recEnd` rules (issue #5)
- Fixed create_wide_survival_data() compatibility with create_mock_data()
- Fixed Roxygen documentation link syntax errors

## Known issues

- Survival variable type must be generated manually with `create_wide_survival_data()` (resolved in 0.5.0, #40)
- Cannot be used in `create_mock_data()` batch generation (requires paired variables) (resolved in 0.5.0, #40)

---

# MockData 0.1.0

Initial release with basic categorical and continuous variable generation.
