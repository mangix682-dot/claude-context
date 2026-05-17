---
inclusion: always
---

# Claude Context — Core Project Steering

This document is the canonical, always-loaded brief for AI agents working in
this repository. It is the project-specific equivalent of a `CLAUDE.md`.

## 1. What this project is

**Claude Context** is an MCP plugin / TypeScript toolkit that gives AI coding
agents semantic search over an entire codebase. It indexes source files into a
vector database (Milvus / Zilliz Cloud) and exposes hybrid search (BM25 + dense
vector) through three surfaces:

- **MCP server** — `@zilliz/claude-context-mcp` (used by Claude Code, Cursor, Codex CLI, Gemini CLI, Windsurf, etc.)
- **VSCode extension** — `semanticcodesearch` ("Semantic Code Search" on the marketplace)
- **Chrome extension** — `@zilliz/claude-context-chrome-extension` (GitHub integration)

All three surfaces are thin wrappers around the same `@zilliz/claude-context-core` package.

## 2. Repository layout

This is a **pnpm monorepo** with TypeScript project references.

```
claude-context/
├── packages/
│   ├── core/              # @zilliz/claude-context-core — indexing engine (publishable)
│   ├── mcp/               # @zilliz/claude-context-mcp   — MCP stdio server (publishable, has bin)
│   ├── vscode-extension/  # semanticcodesearch           — VSCode extension
│   └── chrome-extension/  # Chrome / Chromium extension (private)
├── examples/
│   └── basic-usage/       # Standalone usage example
├── evaluation/            # Python-based retrieval / efficiency benchmarks
├── python/                # Thin Python -> TypeScript bridge for testing
├── docs/                  # User-facing docs (getting-started, dive-deep, troubleshooting)
├── scripts/               # build-benchmark.js
├── ai-context/steering/   # AI agent steering files (this directory)
├── pnpm-workspace.yaml    # workspace = packages/* + examples/*
├── tsconfig.json          # root TS project references; aliases @zilliz/claude-context-core -> packages/core/src
└── package.json           # root scripts (build / dev / lint / typecheck / release)
```

`pnpm-workspace.yaml` only includes `packages/*` and `examples/*`. `evaluation/`
and `python/` are intentionally **not** part of the Node workspace.

## 3. Tech stack & versions

- **Node.js** `>= 20.0.0` (CI tests on 20.x, 22.x, 24.x)
- **pnpm** `>= 10.0.0` (required — `npm` / `yarn` are not supported)
- **TypeScript** `^5.8.3`, strict mode, ES2020 target, CommonJS modules at the root
- **MCP SDK**: `@modelcontextprotocol/sdk` (stdio transport)
- **Vector DB**: Milvus / Zilliz Cloud (`@zilliz/milvus2-sdk-node`, plus a REST fallback `MilvusRestfulVectorDatabase`)
- **Embedding providers**: OpenAI, VoyageAI, Gemini, Ollama (selectable via env / config)
- **Code splitting**: Tree-sitter AST splitter with LangChain character splitter as automatic fallback
- **Languages parsed by AST**: TS, JS, Python, Java, C++, C#, Go, Rust, Scala (others fall back to LangChain splitter)
- **Tooling**: ESLint (`@typescript-eslint`), Jest (core tests), `node --test` + `tsx` (mcp tests), `rimraf` for cross-platform clean

## 4. Common commands

Always run from the repo root unless noted. Never `cd` inside chained commands —
prefer `pnpm --filter <pkg> <script>`.

### Setup
```bash
pnpm install
```

### Build
```bash
pnpm build           # build all packages, then examples
pnpm build:core      # @zilliz/claude-context-core
pnpm build:mcp       # @zilliz/claude-context-mcp (depends on core)
pnpm build:vscode    # VSCode extension (compile)
pnpm clean           # rimraf dist in every package
```

### Dev (watch mode)
```bash
pnpm dev             # all packages
pnpm dev:core
pnpm dev:mcp         # tsx --watch
pnpm dev:vscode      # webpack watch
```

### Quality
```bash
pnpm lint
pnpm lint:fix
pnpm typecheck
```

### Tests
```bash
# core (Jest, runs serially)
pnpm --filter @zilliz/claude-context-core test

# mcp (node --test via tsx)
pnpm --filter @zilliz/claude-context-mcp test
```

### Run / examples
```bash
pnpm --filter @zilliz/claude-context-mcp start          # tsx src/index.ts
pnpm example:basic                                      # examples/basic-usage
node scripts/build-benchmark.js                         # or: pnpm benchmark
```

### Release (maintainers only)
```bash
pnpm release:core
pnpm release:mcp
pnpm release:vscode
```

## 5. Architecture in one page

```
┌─────────────────────────────────────────────────────────────────┐
│  Surfaces                                                       │
│  packages/mcp  packages/vscode-extension  packages/chrome-...   │
└──────────────────────────┬──────────────────────────────────────┘
                           │ depend on
                           ▼
┌─────────────────────────────────────────────────────────────────┐
│  @zilliz/claude-context-core  (packages/core/src)               │
│                                                                 │
│   context.ts ── Context class: orchestrates index + search      │
│       │                                                         │
│       ├── splitter/    AstCodeSplitter | LangChainCodeSplitter  │
│       ├── embedding/   OpenAI | VoyageAI | Gemini | Ollama      │
│       ├── vectordb/    Milvus (gRPC) | Milvus REST | Zilliz utils│
│       ├── sync/        FileSynchronizer + MerkleDAG (incremental)│
│       └── utils/       envManager (~/.context/.env loader)      │
└─────────────────────────────────────────────────────────────────┘
```

Key data flow:

1. **Index**: walk codebase → respect ignore patterns / extensions →
   split files into `CodeChunk`s → embed in batches → upsert into a
   Milvus collection named per absolute path hash.
2. **Sync**: `FileSynchronizer` writes a Merkle snapshot to
   `~/.context/merkle/<md5(absPath)>.json` so re-indexing only touches
   changed files.
3. **Search**: hybrid (BM25 + dense) by default (`HYBRID_MODE=true`),
   falling back to dense-only when disabled. Returns
   `SemanticSearchResult` with `relativePath`, `startLine`, `endLine`,
   `score`, `language`, `content`.
4. **MCP layer** (`packages/mcp/src/`): translates MCP tool calls
   (`index_codebase`, `search_code`, `clear_index`,
   `get_indexing_status`) into core calls. Maintains a snapshot of
   indexed codebases (`SnapshotManager`) and a background sync loop
   (`SyncManager`).

## 6. MCP tools exposed

Defined in `packages/mcp/src/index.ts` and implemented in `handlers.ts`:

- `index_codebase(path, force?, splitter?, customExtensions?, ignorePatterns?)`
- `search_code(path, query, limit?, extensionFilter?)`
- `clear_index(path)`
- `get_indexing_status(path)`

`path` is **always** an absolute path. The MCP server redirects
`console.log` / `console.warn` to stderr — only MCP protocol JSON may go
to stdout. Preserve this when editing `packages/mcp/src/index.ts`.

## 7. Configuration & environment

Environment variables are loaded via `envManager` (in
`packages/core/src/utils/env-manager.ts`), which reads from the process
environment plus an optional `~/.context/.env` global file. The repo's
`.env.example` is the source of truth for variable names.

Most-used variables:

- `EMBEDDING_PROVIDER` — `OpenAI` | `VoyageAI` | `Gemini` | `Ollama`
- `EMBEDDING_MODEL`, `EMBEDDING_BATCH_SIZE`
- `OPENAI_API_KEY` (+ optional `OPENAI_BASE_URL`)
- `VOYAGEAI_API_KEY`, `GEMINI_API_KEY`, `OLLAMA_MODEL`, `OLLAMA_HOST`
- `MILVUS_ADDRESS`, `MILVUS_TOKEN` (Zilliz Personal Key works as token)
- `SPLITTER_TYPE` — `ast` (default) | `langchain`
- `CUSTOM_EXTENSIONS`, `CUSTOM_IGNORE_PATTERNS` (comma-separated)
- `HYBRID_MODE` — defaults to true

User data lives under `~/.context/`:
- `~/.context/.env` — optional global env
- `~/.context/merkle/<hash>.json` — per-codebase Merkle snapshot
- MCP snapshot (indexed codebases) — managed by `SnapshotManager`

## 8. Code conventions

- **TypeScript strict mode** is enforced repo-wide. Do not loosen it.
- ESLint config (`.eslintrc.js`):
  - `@typescript-eslint/no-unused-vars` is an error (prefix with `_` to silence)
  - `@typescript-eslint/no-explicit-any` is a **warning** — avoid `any`, but it is not blocking
  - `*.js` and `*.d.ts` are ignored
- Imports go at the top of files. Public re-exports are centralized in
  each package's `src/index.ts` (and per-subdir `index.ts` in core).
- Prefer narrow, additive edits. Match existing style — many files use
  4-space indentation, single quotes, explicit types on public APIs.
- Cross-platform: build scripts use `rimraf`, paths use `path.join` / `path.resolve`.
  Don't introduce shell-specific or POSIX-only commands.
- Logging in MCP: use `console.error` for diagnostics, never raw
  `process.stdout.write` for non-protocol output.
- New embedding providers extend `Embedding` (`base-embedding.ts`) and
  must be re-exported from `packages/core/src/embedding/index.ts`.
- New splitters implement `Splitter` (`packages/core/src/splitter/index.ts`)
  and should respect `chunkSize` / `chunkOverlap`.

## 9. Default ignore / extension lists

`packages/core/src/context.ts` defines `DEFAULT_SUPPORTED_EXTENSIONS`
and `DEFAULT_IGNORE_PATTERNS`. Both are merged with user-provided
`customExtensions` / `customIgnorePatterns` (plus `.gitignore`-style
patterns). When changing defaults, update **both** the constants and
`docs/dive-deep/file-inclusion-rules.md`.

## 10. Testing discipline

- `packages/core` uses Jest. Test files live next to sources as
  `*.test.ts` (e.g. `context.abort.test.ts`,
  `context.ignore-patterns.test.ts`, `context.splitter.test.ts`,
  `embedding/gemini-embedding.test.ts`).
- `packages/mcp` uses `node --test` via `tsx`
  (`snapshot.request-options.test.ts` is an example).
- For non-trivial changes in `core` or `mcp`, add or update a test
  alongside the change. Never delete or weaken existing tests without
  explicit user direction.
- `evaluation/` is a separate Python project (pyproject + uv) for
  retrieval-quality / token-efficiency benchmarks. It is not part of CI
  unit tests.

## 11. Things to be careful about

- **Do not break the MCP stdout contract.** Only JSON-RPC frames may be
  written to stdout from `packages/mcp`.
- **Collection names** are derived from a hash of the absolute codebase
  path with a max length of 255. Don't bypass `Context`'s naming logic.
- **Indexing is cancellable** via `AbortSignal`; respect
  `IndexAbortError` and don't swallow it as a generic failure.
- **Merkle snapshots are persistent state.** Changing the snapshot
  schema requires a migration path (see how `CodebaseSnapshotV1` is
  handled in `packages/mcp/src/snapshot.ts`).
- **`packages/chrome-extension`** runs in a browser; Node built-ins are
  polyfilled via webpack. Don't import Node-only APIs there.
- **Windows is a first-class target.** Use cross-platform tooling and
  set `git config core.autocrlf false` when developing on Windows.

## 12. When in doubt

- User-facing usage → `README.md` and `docs/`
- Contribution workflow → `CONTRIBUTING.md` + per-package
  `packages/*/CONTRIBUTING.md`
- MCP env / configuration → `docs/getting-started/environment-variables.md`
  and `packages/mcp/src/config.ts`
- Indexing / sync internals → `packages/core/src/context.ts` and
  `packages/core/src/sync/synchronizer.ts`
