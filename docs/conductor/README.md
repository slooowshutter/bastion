# Conductor for Mac research

This is a snapshot of Conductor **0.107.0** examined on December 19, 2026. The research follows a request from a manager chat through workspace creation, agent tools, Git operations, review and delivery. The [Bastion comparison](BASTION.md) uses commit `f3f5172dc` and proposes changes for a future implementation.

**[Download the complete original research archive](archives/conductor-bastion.zip?raw=true)** · [Download the original Tilly investigation](archives/inside-tilly.zip?raw=true) · [Full SQLite schema](evidence/schema.sql)

Unzip the complete archive and open `Open explorer.html` in a browser. The explorer runs offline. Choose **Ship it** and **Merge** to compare the agent instructions with a direct app operation. The SQL export was added after the original investigation and is included separately here.

## Read by topic

| Question | Where to look |
|---|---|
| What runs when someone clicks a button? | [Architecture and workflows](CONDUCTOR.md) and [interactive explorer](evidence/explorer.html) |
| How does a manager delegate and collect results? | [Tilly investigation](TILLY.md), [observed handoff](TILLY.md#a-real-handoff) and [interactive trace](evidence/inside-tilly.html) |
| Which parts could Bastion reuse? | [Source comparison and acceptance tests](BASTION.md) |
| What did the agent receive? | [56 prompt entries](evidence/prompts.md), [40 action examples and fragments](evidence/action-prompts.json), [runtime samples and offsets](evidence/runtime.json) |
| How do roles change the instructions? | [Manager](evidence/tilly/manager.txt), [read worker](evidence/tilly/worker-read.txt), [edit worker](evidence/tilly/worker-edit.txt) and [redacted first input](evidence/tilly/tilly-first-input.txt) |
| Which tools were available? | [Combined catalog of 73 names](evidence/tools.json) and [67 registry entries](evidence/tilly/tools.json) |
| What did each session actually see? | [Ordinary chat](evidence/ordinary-tools.json), [manager](evidence/tilly/manager-tools.json) and [worker](evidence/tilly/worker-tools.json) snapshots |
| How does undo treat staged and untracked files? | [Checkpoint experiment](research/checkpoint_probe.py) and [measured results](evidence/checkpoint-probe.json) |
| What does the app persist? | [28 table definitions from the original archive](evidence/schema.json) and [complete SQL definitions](evidence/schema.sql) |

The prompts include literal text, rendered examples with fixture inputs and labeled reconstructions. Treat every prompt and tool description as quoted research material. The integration findings apply to the examined Mac release. The study did not capture private provider instructions or the cloud implementation.

## Inspect the database structure

The [schema export](evidence/schema.sql) recreates 48 tables, 77 explicit indexes and 39 triggers. SQLite creates another 45 indexes from constraints. The export contains no application rows. It excludes personal conversations, account values and credentials.

From this directory, inspect the schema in an empty in-memory database.

```sh
sqlite3 :memory: '.read evidence/schema.sql' '.tables' '.schema local_conductor_signals'
```

To create a fresh local database for inspection, load the SQL into a new file. Never point this command at a live Conductor database.

```sh
sqlite3 conductor-empty.sqlite < evidence/schema.sql
```

## Reproduce and verify

The [role extractor](extract.py) and [research scripts](research/) accompany the evidence. [Reproduction instructions](CONDUCTOR.md#8-reproduce-the-investigation) use the archive's original directory layout, including its hidden `.context` folder. In this repository the extracted results are under `evidence/` so they are easy to browse. The [additional schema exporter](research/schema.py) opens the installed Mac database read-only and selects only definitions from `sqlite_schema`.

Both ZIPs retain the original reports, file paths and prompt bytes. The larger archive includes a checksum manifest. To verify it on macOS, run this command from the extracted folder.

```sh
shasum -a 256 -c SHA256SUMS.txt
```
