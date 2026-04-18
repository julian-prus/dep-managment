# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

---

## [Unreleased]

---

## [1.0.0] — 2026-04-18

### Phase 1: Core Scripts & Unit Tests

Initial implementation of the Centralized Dependency Governance Pipeline
as defined in the PRD. This phase establishes the foundation: all shell
scripts that power the governance workflow and their corresponding unit tests.

### Added

#### Parent POM (`pom.xml`)
- Converted `pom.xml` to a proper parent POM (`<packaging>pom</packaging>`).
- Moved all dependency declarations into `<dependencyManagement>` — this is
  now the single source of truth for approved dependency versions org-wide.
- Upgraded all dependency versions to current stable releases (slf4j 2.0.13,
  logback 1.5.6, Jackson 2.17.1, Guava 33.2.1-jre, JUnit 5.10.2, etc.).
- Added `maven-enforcer-plugin` with `dependencyConvergence` rule to fail CI
  builds when unapproved or divergent dependencies are introduced.
- Added `<pluginManagement>` for `maven-compiler-plugin` (3.13.0) and
  `maven-surefire-plugin` (3.2.5).

#### Scripts (`scripts/`)

- **`extract-deps.sh`** — Resolves all Maven dependencies for a project using
  `dependency:tree` and produces a sorted flat file classifying each dependency
  as `direct` or `transitive`. Accepts a pre-built tree file for offline/test use.

- **`diff-deps.sh`** — Computes the set of dependencies introduced on a PR
  branch (vs the base branch) that are not declared in the parent POM's
  `<dependencyManagement>`. Outputs a structured JSON file
  (`new-unapproved-deps.json`) listing each unapproved dependency with its
  coordinates, scope, and classification.

- **`scan-dependency.sh`** — Queries the OSS Index API for vulnerability data
  and Maven Central Search API for the latest published version and license
  information for a single dependency. Outputs a self-contained JSON report.
  Designed to be API-URL-overridable for testing. Handles API timeouts and
  errors gracefully, always producing a valid output file.

- **`generate-report.sh`** — Reads a directory of scan JSON files and assembles
  a Markdown PR body. The report includes per-dependency tables (requested
  version, latest version, is-latest flag, license, vulnerability summary,
  Maven Central and OSS Index links), collapsible vulnerability detail blocks,
  and a reviewer checklist.

- **`create-parent-pr.sh`** — Orchestrates the full parent POM PR creation
  workflow: clones `org-parent-pom`, creates a timestamped branch, inserts
  new `<dependency>` entries into `<dependencyManagement>`, commits and pushes,
  opens a PR via the GitHub REST API with the generated report as the body,
  assigns labels (`dependency-approval`, `auto-generated`), and optionally
  assigns reviewers. Outputs the new PR URL to stdout.

#### Tests (`tests/`)

- **`tests/unit/test_extract_deps.bats`** — 11 tests covering: correct output
  format, direct/transitive classification, deduplication, sorted output,
  empty dependency tree, and argument validation.

- **`tests/unit/test_diff_deps.bats`** — 11 tests covering: new dep detection,
  transitive dep detection, approved dep filtering, empty-diff case, JSON
  output structure, type field formatting, version-bump exclusion, and missing
  file error handling.

- **`tests/unit/test_scan_dependency.bats`** — 11 tests covering: output file
  creation, required JSON fields, correct coordinate embedding, package URL
  format, vulnerability array structure, `isLatest` flag accuracy, argument
  validation, and graceful degradation when APIs are unreachable or return
  empty responses.

- **`tests/unit/test_generate_report.bats`** — 16 tests covering: Markdown
  output structure, header/author/repo/PR-number presence, all required table
  fields, reviewer checklist, direct/transitive badge labelling, vulnerability
  detail blocks, `isLatest` rendering, and error handling.

- **`tests/unit/test_create_parent_pr.bats`** — 11 tests covering: pom.xml
  dependency insertion correctness, XML well-formedness after insertion, branch
  naming convention, multi-dependency insertion, missing-token/missing-file
  error handling, and PR URL output.

#### Test Fixtures (`tests/fixtures/`)

- `sample-dep-tree.txt` — Realistic Maven `dependency:tree` output for a
  sample service with direct and transitive deps at multiple nesting levels.
- `sample-parent-pom.xml` — Minimal parent POM with `<dependencyManagement>`
  containing the approved dep set, used as a reference in diff and PR tests.
- `sample-child-pom.xml` — Example child project POM that inherits from the
  parent and introduces one unapproved dependency.
- `ossindex-response.json` — Canned OSS Index API response with one HIGH
  vulnerability for use in scan and report tests.
- `maven-search-response.json` — Canned Maven Central Search API response
  with `latestVersion` set to a newer version, enabling `isLatest: false` tests.
- `sample-deps-pr.txt` / `sample-deps-base.txt` — Pre-extracted dependency
  list pairs that represent a PR introducing two unapproved dependencies.

---

[Unreleased]: https://github.com/example-org/dep-managment/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/example-org/dep-managment/releases/tag/v1.0.0
