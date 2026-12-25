# Never guess contact names in time tracking records

Amend ADR-0005 and ADR-0006: a name that fits several contacts, or a first name followed by a surname nobody has, is left for the user to answer instead of being linked.

- Status: accepted
- Date: 2026-12-25

## Context

`w/ Daniel` used to link every Daniel. That was fixed for new records, but re-parsing staged records was additive only, so old double matches stayed. `w/ Daniel Cho` also linked Daniel Park when he was the only Daniel.

## Decision

1. The matcher returns **unresolved names** next to the matched contacts. The staging queue asks "Which Daniel?" or offers to add the person as a contact.
2. A capitalized word right after a first name is a surname and has to fit. Lowercase words are not, because comments like `w/ daniel boba` are common.
3. Re-parsing removes a contact from a pending candidate only when it is one of the possible answers to an unresolved name.
4. People the user confirms are stored as a `drafted` resolution. Drafted candidates are never re-matched.
5. A candidate needs at least one contact before it can be saved.
6. The contact picker keeps its query after a pick, replacing the auto-clear in ADR-0006.

## Consequences

More questions for people whose comments use first names that several contacts share, and no silent wrong links. A lowercase unknown surname (`w/ daniel cho`) still links the only Daniel. Interactions already saved with a wrong double match are not changed.
