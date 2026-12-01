# Working on AshQuick

## Code comments

A comment says **why**, never **what**. Keep a comment only when the code
alone cannot tell the reader the reason, such as:

- a security reason (what an attacker could do without this line),
- a Postgres or Ash behaviour the code depends on or works around,
- a known flake or a timing issue in a test.

Do not write a comment that restates what the next lines do, names the
function that is called, or tells the history of a change. That kind of
comment goes stale when the code changes and nobody notices.

When you trim comments, keep the security, Postgres and Ash reasons.

## Docs

- Docs (README, guides, moduledocs, `@doc`) describe current behaviour only.
  Avoid "no longer", "used to" or "since version". History belongs in the
  commit message and the PR description.
- Write simple English: short sentences, common words.
- Wrap Markdown at 80 columns.
- A public doc names only public modules and functions. Do not point a host
  at a module with `@moduledoc false` or a function with `@doc false`.
- An example with `iex>` must run as a doctest. `test/doctests_test.exs`
  fails when a module has one and no test runs `doctest` on it.

## Every change keeps its docs and comments true

When a change removes or changes behaviour, update every doc and comment
that describes it in the same PR. Before you open the PR:

1. Search `lib/`, `guides/`, `README.md`, `usage-rules.md`, `usage-rules/`,
   `example/` and `test/` for the names of what you changed or removed
   (functions, options, DSL entries, events, error messages), and fix each
   place that still describes the old behaviour. For a deleted module this
   search is the only guard: the docs build below does not catch it.
2. Read every comment and doc inside the lines you touched. It must still
   be true.
3. Run `MIX_ENV=dev mix docs --warnings-as-errors`. It fails when a doc
   names a function or type that is gone, or a module or function that is
   hidden. It does not catch a module that does not exist. CI runs it too.
4. Run `mix test test/guides_test.exs test/doctests_test.exs`. They run the
   `iex>` examples, parse every Elixir example in the README, the guides and
   the agent skill (`usage-rules/skills/ash-quick/SKILL.md`), and check that
   every module and function they name exists and is public.
5. When a change alters what a host writes or sees, check the agent skill
   too. It is a short map of the library, and agents trust it.

A reviewer checks the same things: the docs and comments in the diff match
the code, and nothing outside the diff still describes removed behaviour.

`CHANGELOG.md` is not edited in PRs. It is written in one release PR.
