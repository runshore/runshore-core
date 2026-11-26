/*
Package scope manages the active orchestration scope for the
Database Assessment Platform.

Responsibilities

  - Persist current orchestration provider
  - Validate provider changes
  - Provide thread-safe access
  - Expose a single manager used by HTTP routes

Business logic belongs in this package.

HTTP routing belongs in routes/.
*/
package scope
