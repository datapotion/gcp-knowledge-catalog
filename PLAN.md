# PoC plan: does Knowledge Catalog context make a data agent more accurate?

Status: **approach approved (code written here, run by you in Cloud Shell)**. Nothing created in Google Cloud yet.
Prices checked 2026-12-22; confirm on Google's pricing pages before approving.

## 1. The test in one line
The same ADK agent answers the same 20 retail questions twice: first seeing raw
BigQuery schemas only (baseline), then with Knowledge Catalog tools as well
(context). We compare accuracy, wrong-table picks, bytes scanned and latency.

## 2. Where it runs: Google Cloud Shell
Nothing is installed or run on the local PC. Cloud Shell normally includes gcloud,
bq, Python, Terraform and git; Phase 0 starts by checking the versions.

| Cloud Shell trait | What the PoC does about it |
|---|---|
| Only `$HOME` persists (5 GB); the VM is temporary | Repo and Python venv live under `$HOME`; the ~300 MB of data is generated, loaded, then deleted locally |
| Sessions disconnect when idle and have usage limits | `run_eval.py` saves each answer to BigQuery as it finishes and resumes where it stopped |
| Terraform state would sit only in `$HOME` | State goes in a versioned Cloud Storage bucket, created by a bootstrap script and removed last by teardown |
| Signed in as you | No service-account keys. If a library rejects the built-in credentials, run `gcloud auth application-default login` |

## 3. Inputs I need from you
1. **Project ID.** A new, empty project is best, so teardown can't touch anything else.
2. **Region.** I recommend `us-central1`: BigQuery, the catalog and context sets
   all live there, and `lookupContext` uses the asset's region.
3. **Budget limit**, **₹300 (decided).** It drives the alerts below.
4. **Gemini model.** A Flash-class model is enough and keeps cost down; Pro is optional.
5. Can you grant **Billing Account Costs Manager**, so Terraform can create the
   budget alert? If not, you'll create the budget in the console.

## 4. Architecture
```
BigQuery dataset  retail_raw   (7-8 messy synthetic tables)
BigQuery dataset  kc_poc_eval  (eval results)
Knowledge Catalog (same region)
  ├─ aspect type  governance   owner, pii, certified, deprecated, replaced_by
  ├─ glossary     retail_glossary (~12 terms linked to columns)
  ├─ context set  retail_examples (Query Template entries = example SQL)  [Preview]
  └─ data product Retail Sales (Certified)
ADK agent (Python, Gemini on Vertex AI)
  baseline tools : list_tables, get_schema (names+types), run_query, submit_answer
  context tools  : the same + remote MCP https://dataplex.googleapis.com/mcp
                   (search_entries, lookup_context, lookup_entry)       [Preview]
```

## 5. Phases and approval gates
| # | Phase | What happens | Gate |
|---|---|---|---|
| 0 | Setup | Repo skeleton, Terraform for APIs, datasets and budget. `terraform plan` only. | **Approve before `terraform apply`** |
| 1 | Data | Generate and load synthetic data. Write 20 questions, verified SQL and expected results. Draft the glossary, labels and example queries. | **Review questions and catalog draft** |
| 2 | Baseline | 20 questions × 1 run (repeats if money is left), schemas only. Results go to `kc_poc_eval.runs`. | **Review baseline numbers** |
| 3 | Context | Terraform and scripts publish catalog content; run a leakage check; confirm the content is searchable. | **Approve before `terraform apply`**, then review |
| 4 | Evaluation | The same runs with catalog tools. Compare both runs; write the README. | **Final review** |

### Phase 1 detail: data
Planned tables (cryptic names on purpose, about 300 MB in total):
- `cst_mstr`: customers. `eml` and `phn` are personal data. `sgmt_cd` is a coded segment.
- `ord_hdr`: orders. **Two revenue columns:** `rev_amt` (gross, including tax and
  shipping) and `rev_net` (net of discounts and refunds). `sts_cd` codes: C, X, R, P.
  `tst_flg` marks test orders that must be excluded.
- `ord_ln`: order lines. `prd_cat`: products. `rtn_txn`: returns and refunds.
  `str_loc`: stores and regions. `fx_rt`: daily FX rates (orders arrive in mixed currencies).
- `sales_hist_v1`: **deprecated.** Its data stops in mid-2025, uses old definitions,
  and has names that look more appealing than the real tables.

Questions: about 14 that only the "mess" makes hard (revenue definition, deprecated
table, status codes, test orders, currency) and about 6 controls where context
shouldn't matter. Each comes with verified SQL and a stored expected result.

### Phase 3 detail: catalog
- No test question or its SQL goes into the catalog. Example SQL covers *other*
  questions. A leakage check (embedding similarity plus manual review) compares
  every example with every test question, and you see the table.
- Terraform handles the aspect type, glossary and terms (google provider) and the
  data product (google-beta; to verify). Python handles attaching aspects to
  BigQuery entries, linking terms to columns, and context-set entries, which
  Terraform may not cover.
- Before Phase 4 runs, a check confirms that `search_entries` returns the new content.

### Phase 4 detail: scoring
- The agent must call `submit_answer(sql)`. The harness runs that SQL and compares
  its result with the expected result in code: order-insensitive, numbers within ±0.5%.
  No LLM judges the answers.
- Wrong-table pick: the tables a job referenced (from job statistics) include a
  table on that question's "forbidden" list, such as the deprecated one.
  Wrong-column picks, such as `rev_amt` used for revenue, are detected with sqlglot.
- We also log bytes billed, wall-clock latency, tool calls and LLM tokens.
- Both runs use the same model, base prompt, temperature, maximum turns and questions.
  The only difference is the extra tools.
- Caveat: 20 questions with 1 run each is a very small sample, so this shows a direction, not proof. The README reports results
  per question and flags any difference that could be noise.

## 6. Cost: spending limit ₹300
The owner stops the PoC if spend reaches **₹300** (about $3.3 at an assumed ₹90 per USD,
less if GST is added). This is a manual stop: nothing shuts off billing automatically.

To fit, the evaluation starts with **1 run per question** (20 questions × 2 agents =
40 answers) on a low-cost Flash model. Repeat runs are added only if money is left.

| Item | Assumption | Estimate |
|---|---|---|
| Gemini, 40 answers | ~1.4M input, ~0.08M output tokens at $0.50 / $3.00 per 1M (Gemini 3 Flash; confirm price and availability) | about $1 = ₹90 |
| Gemini, development and smoke tests | 5-question set, few rounds | about $0.5–0.8 = ₹45–70 |
| BigQuery | about 20 GB, inside the 1 TiB monthly free tier if unused | ₹0 |
| Catalog and storage | very small | under ₹20 |
| **Total** | | **about ₹135–180 before tax** |

Token counts are assumptions, measured in the first smoke test. If the revised
estimate doesn't fit, we cut questions or change model before the full run.

## 7. Cost risks and controls
| Risk | Control |
|---|---|
| The agent loops and burns tokens | At most 15 turns per question; token cap per run; development uses a 5-question smoke set |
| A query scans far more than expected | `maximum_bytes_billed` = 1 GB on every query, plus a dry run before each query |
| Many queries together run up a bill | Daily BigQuery quota, set by you in the console (0.1 TiB, or 1 TiB if decimals are refused; the default is 200 TiB) |
| A budget only sends alerts, and billing data can lag by hours | Alerts at 25%, 50%, 90% and 100% of ₹300. The evaluation script keeps a running total of its estimated Gemini spend and refuses to continue past ₹200, leaving room for lag and tax |
| Newer Flash models cost about 3× more on input from 1 Jan 2027 ($1.50 per 1M) | Use the cheaper model above, and check the price before Phase 2 |
| Vertex regional endpoints cost about 10% more | Use the global endpoint (synthetic data, so no residency concern) |
| Catalog features that bill by processing (profiling, quality, data insights, discovery scans) | None of them are turned on |
| Resources forgotten after the PoC | `teardown.sh` deletes only what the PoC created. **It never deletes the project.** |

## 8. Preview features this PoC relies on
- `lookupContext` (Preview since 4 Jun 2026)
- Remote MCP server (Preview)
- Context sets / Query Template entries (Preview). Fallback: a `queries` aspect.

GA features used: glossary, aspects, entry links, data products, natural-language search.
Preview features can change or break. Any such failure will be recorded in the README.

## 9. Repo layout
```
config.env.example    settings template; your config.env stays out of git
bootstrap.sh          version checks, Terraform state bucket
terraform/            APIs, datasets, budget, aspect type, glossary, data product
data/                 generate.py, load.py
questions/            questions.yaml (question, SQL, expected result, forbidden tables)
catalog/              glossary.yaml, governance.yaml, examples.yaml, publish.py, leakage_check.py
agent/                agent.py, bq_tools.py, catalog_tools.py (MCP toolset)
eval/                 run_eval.py, score.py, report.py
teardown.sh
README.md             results write-up (Phase 4)
```
