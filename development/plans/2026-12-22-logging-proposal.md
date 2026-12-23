# Proposal: Shared Problem Reporting for MockData, recodeflow and cchsflow

For Doug Manuel and Yulric Sequeira, December 22, 2026. Doug has approved building this in MockData as a prototype for recodeflow. Yulric's comments are welcome at any point.

## What we propose

We should report problems the same way in all three packages, starting in MockData. The first step is a shared record for each problem. Log files and verbosity settings can follow, using the same record.

## What we already have

Doug's scope and specification and Yulric's shorter requirements document were both in [recodeflow pull request 50](https://github.com/Big-Life-Lab/recodeflow/pull/50). Only the shorter one was kept, and it is now in [pull request 43](https://github.com/Big-Life-Lab/recodeflow/pull/43). They agree on messages people can act on, documented levels, a summary at the end of a run, and derived functions that work without logging code.

Yulric left the points below for a later specification, and they are not in the surviving document. Doug asked for the first two to be brought back.

- Row-level detail, together with counts by type of problem
- A gradual path for authors of derived functions, from no logging to a custom function
- Work continues on other variables after one fails
- Base R warnings by default, with no new required packages

## The shared record

Each problem is one row with six columns.

| Column | Example |
|---|---|
| `level` | `error` |
| `id` | `range_unreadable` |
| `where` | `years_a` |
| `problem` | has no parseable continuous range in recStart. |
| `cause` | recStart is 'copy'. |
| `action` | Add a row with the range of valid values, such as [0,100]. |

**A fixed identifier.** `id` names the kind of problem and does not change when a message is reworded, so code can count or select problems by it. Problems without an identifier of their own are given `other`. The help page of `mock_data_problems()` lists them all.

The prototype uses three of Doug's six levels: `error`, `warning` and `info`. recodeflow would add columns for the database and the number of rows affected.

**No personal values.** A record may quote a worksheet cell or an answer code. It must not quote a value from a person's data, because logs are often shared. Row-level detail would give row numbers and counts, with small counts hidden for restricted data. Neither earlier document covers this.

## Does an error stop the run?

Pull request 50 left this open. In the prototype, MockData checks every variable, then stops once with the full list. Skipping failed variables is a choice the user makes, and each skipped variable is named.

## The trial in MockData

[Issue 72](https://github.com/Big-Life-Lab/MockData/issues/72) is the trial. With the cchsflow worksheets for `cchs2005_m`, one error now lists all 13 of the 188 variables that cannot be generated. Before, the user saw one at a time. We learned three things.

- **Group identical problems.** The 13 variables had only two different problems, so the list is two lines long.
- **Allow for R's limit.** R cuts a printed error at 1,000 bytes by default. Longer lists are also printed as a message.
- **Base R is enough so far.** The error carries the records as a data frame, and MockData needs no new package.

## Next steps

The MockData prototype also groups warnings at the end of the run, lets the user skip failed variables (`on_problem = "skip"`), and lists the records with `mock_data_problems()`. An optional run file (`log_file`) records the settings, seed, package versions, worksheet checksums and problems.

1. Review the prototype.
2. Use it in `rec_with_table()`, with counts by problem and rows affected.
3. Use it in cchsflow version 4, for derived functions.

## Questions for recodeflow

1. Does the prototype suit `rec_with_table()`, in particular the six columns and stopping once?
2. Should `variable_details` gain `log_type` and `log_message` columns, as Doug suggested in pull request 50? We suggest waiting until step 2.
3. recodeflow could use rlang for this, while MockData stays with base R. Is that acceptable if the record is the same?
