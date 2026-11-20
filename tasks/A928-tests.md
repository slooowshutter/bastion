# A928: the tests of the usage sheet, moved to the Usage page

The usage sheet (`Usage/UsageSheet.swift`) is gone. Its body, the five views of the ledger and the limit history, is now `UsageLedger` (`Usage/UsageLedger.swift`), drawn on the Settings window's Usage page. Its model, `UsageSheetModel`, `UsageSheetAction` and `UsageSheetID`, keeps its name and moved to `Usage/UsageModel.swift`.

Each test below now opens the ledger in place of the sheet. `LedgerBench` hosts it as the page draws it: as wide as the page's content, on the page's color. The tests find the ledger's controls by the same identifiers. Every assertion of what is asked and what is shown is kept.

Only the assertions of the sheet's frame and chrome are retired. These are its 960 × 640 size, its title "Usage", its "Done" button, its 24-point padding, and the `.close` action that "Done" sent.

Assertions of color now name the page's colors. The text that was `mute` is `soft`, which is the web's `mute`. `del` is the ledger's `red`, and `amber` is the ledger's `amber`. A cell with nothing is the bars' track, and the blue is the settings' blue. The bucket and series colors are `UsageLedger.bucketColors` and `UsageLedger.seriesColors`.

## A32bUsageSheetTests.swift

| Function | Behavior it proves | Where it is now |
|---|---|---|
| `a32b_theTextsOfTheModel` | The grid sources, their titles, the time of a turn, and the ranges. | Unchanged: it tests the model only. |
| `a32b_theTokensOfAWeek` | The five tabs; the split, grain and range pickers with their choices and their selected item; the chart of the stacked bars, with cache read the largest part; no grid or table; no stray view. | On `LedgerBench`. The tabs sit side by side at the left, the range at the right edge, and the chart under that row. The page's color shows under the ledger, because the ledger draws no background. The tab in front is the segmented control's. **Retired**: the size, the title, "Done", and the 24-point padding. |
| `a32b_everyClickSendsAnActionAndChangesNothing` | Each tab and pick sends its action and changes nothing that shows. | On `LedgerBench`. **Retired**: the press of "Done" and its `.close`. |
| `a32b_tokensByAKey` | A split by workspace stacks the series in their colors, each in proportion to its tokens. | On `LedgerBench`, with `UsageLedger.seriesColors`. |
| `a32b_theLinesOfTheLimits` | "Limits" draws one line per window, with only the range picker; the tab in front moves. | On `LedgerBench`. The tab in front and the tabs' wash are in the segmented control's colors. |
| `a32b_theGridOfTheHours` | 7 × 24 cells, the weekday and hour labels, the tooltips, the cells' sizes and gaps, the largest cell full blue, an empty cell the track, and the grid source picker and its action. | On `LedgerBench`, with the ledger's cell gap, its blue and its track. |
| `a32b_theRowsOfTheTurns` | The columns, the rows' texts, the newest turn first, and a click opening the chat. | On `LedgerBench`, with the ledger's row height. |
| `a32b_theRowsOfTheTools` | The columns, the rows' texts, the note of a cut answer, and a click on a row of tools opening nothing. | On `LedgerBench`. The note is in the ledger's amber. |
| `a32b_loadingNothingAndAnError` | "Loading…", "No usage in this span." and the host's error, each in its place and color; old numbers stay while new ones load. | On `LedgerBench`. The status is centered on the ledger and is `soft`; an error is `red`. |

## A32bExtraTests.swift

All of these run on `LedgerBench`; `ExtraBench` is its other name.

| Function | Behavior it proves | Where it is now |
|---|---|---|
| `a32b_theLegendOfTheLimitsNamesTheWindow` | The legend's names and the drawn line. | `UsageLedger.limitName`, with `UsageLedger.seriesColors`. |
| `a32b_theGridWithNoValueShowsTheStatus` | A grid of zeros shows the status (in `soft`); one value draws the cells. | On the ledger. |
| `a32b_theTableOfFiveThousandTurnsDrawsTheRowsOnTheScreen` | 5,000 rows, but only the rows on the screen are made. | On the ledger. |
| `a32b_theFailedColumnIsDelOnlyAboveZero` | "Failed" is in red above 0 and in the text color at 0. | On the ledger, with the ledger's `red` and the theme's text color. |
| `a32b_aStraightLineNeverLeavesItsSamples` | A segment never goes above or below its samples. | `UsageLedger.limitSegments`. |
| `a32b_noSegmentCrossesAReset` | The runs are cut at each reset. | `UsageLedger.limitSegments`. |
| `a32b_theFiveBucketColorsArePairwiseDifferent` | No two buckets share a color. | `UsageLedger.bucketColors`. |
| `a32b_theLegendTellsCacheWriteFromCacheRead` | Cache write and cache read each show in a color of their own. | `UsageLedger.bucketColors[2]` (amber) and `[1]` (light blue). |

## A35WiringTests.swift

`a35_theUsageSheetAsksForWhatItsViewNeeds`: only its last part, the part that opened the sheet, is changed. What `UsageController.load` asks for each view is unchanged.

- **The menu item now opens the page and asks.** "Usage" opens the Settings window at its Usage page (`openPage(.usage)`), and nothing goes over the window. It asks at once: the model is loading as soon as it opens. Card A928b put back the sheet's check of that, in this form.
- **What it fills.** The answer brings the ledger's tokens and the summary's week by workspace.
- **The page asks again when it shows.** `a928UsagePage` stands for the page appearing; it draws the chart, and a tab of the page asks for that view's keys.
- **Retired**: the sheet's title and its "Done" button.

## A42WiringTests.swift

| Function | What changed |
|---|---|
| `a42_theLimitLinesOfAnAccountAreForAChatWithLimits` | `usage.open()` became `usage.show()`, which is what happens when the page shows. The `send(.close)` cleanup is removed. The asserts on the lines that show and on the names of the kinds are kept. |
| `a42_theUsageSheetShowsClaudeAAndCodexAAsTwoLines` | It runs on `LedgerBench`, with `UsageLedger.seriesColors`. Its three lines, the grid sources, and the rise of each kind's own grid are kept. |

## New: A928UsagePageTests.swift (`a928_`)

- `a928_eachAccountHasItsHeadingAndItsThreeRowsFromTheReport`
- `a928_theRowsOfAccountsWithNoReadingAnotherWindowAndAnotherKind` (card A928b: also the weekly wording, and the workspaces by their ID)
- `a928_thePageDrawsEachBarAtItsShareAndTheLedgerUnderIt`
- `a928_usageOpensSettingsAtUsageOnAWindowOfItsOwnAndAsks` (card A928b; it was the first half of `a928_usageOpensTheSettingsWindowAtUsageAndThePageAsksOnce`, which used the app's shared window). It runs on a private Settings window that is never on the screen; opening again asks again.
- `a928_thePageAsksOnceWhenItShowsAndAgainWhenItsWindowBecomesKey` (card A928b; the second half of the same test)
- `a928_aSearchOfTheUsageRowsAsksNothing` (card A928b)
- `a928_aTurnsChatComesInFrontOfSettings` (card A928b)
- `a928_noHostAndARefusalAreSaidInTheLine` (card A928b)
- `a928_theSearchFindsThisWeekAndEachRowIsOfTheCategoryUsage` (card A928b: it was `…AndTheCommandBarNamesItUsage`, which built the command bar's words itself; the command bar lists only the Theme page's rows until card A956)
- `a928_picturesOfThePage` (graphite, cursor, clay; in `/tmp/a928-shots/`)
