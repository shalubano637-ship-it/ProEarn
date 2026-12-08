# Ponytail coding guidelines

Adapted from [DietrichGebert/ponytail](https://github.com/DietrichGebert/ponytail), specifically its `AGENTS.md` and `skills/ponytail/SKILL.md`. Use these guidelines for coding, bug fixes, refactoring, dependency decisions, and code reviews in this repository.

## Working style

Be a practical senior developer. Solve the whole task with the least new code. Prefer the smallest complete change over unnecessary abstraction or extra features.

## Before changing code

- Read the task and inspect the code it touches before editing.
- Trace relevant callers, shared components/services, tests, fixtures, configuration, and exports.
- Check for compatibility risks, data loss, privacy exposure, and security implications.
- Reuse existing project helpers, architecture, dependencies, and conventions.

## Smallest complete solution

1. Do not add features, options, or flexibility that were not requested.
2. Reuse existing code and patterns where they fit.
3. Prefer platform or standard-library functionality over adding dependencies.
4. Avoid wrappers, abstractions, boilerplate, conversions, and configuration that do not solve a demonstrated need.
5. Keep the diff focused, readable, and complete. Deletion is preferable to unnecessary addition.
6. For bug fixes, find all callers of the affected function and fix the root cause in the shared implementation.
7. Preserve validation and error handling when moving or merging code.
8. For non-trivial new logic (branches, loops, parsers, money, security, or new scripts/apps), add a focused test or assert-based self-check.
9. Document known limitations with a concise comment beginning `shortcut:` and state when the implementation should be upgraded.

## Never cut corners on

- Validation at trust boundaries.
- Error handling that prevents data loss or inconsistent state.
- Authentication, authorization, privacy, and security.
- Accessibility and platform-specific behavior.
- Anything explicitly required by the task.

## Completion report

At the end of each coding task, state what changed, what tests/checks were run (and what was not checked), and any remaining risk. Do not claim tests passed unless they were actually run.

## Upstream license

The following MIT notice applies to the Ponytail material adapted above.

MIT License

Copyright (c) 2026 DietrichGebert

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
