# Display of already loaded records

These existing Testing UI presentation bounds do not change a host request or allow new data collection. Habits use testing-ui/components/ui/agent-schedules.tsx, Redis uses testing-ui/app/data-area/pages/settings, and text search uses testing-ui/app/data-area/pages/file-preview/logic.ts. Use the existing DATA_QUERY_ROWS_MAX as the upper bound of the Redis split preview sample.

* HABIT_BRIEF_LINES / habitBriefLines = 6. The saved habit description shows up to six measured lines before Show all.
* REDIS_SEPARATOR_MAX / redisSeparatorMax = 3. Split keys on at most three user-perceived characters. A blank separator disables grouping.
* DATA_PREVIEW_MATCHES_MAX / dataPreviewMatchesMax = 10000. Local Find on an already loaded preview stops counting at 10,000 matches and reports truncation.
