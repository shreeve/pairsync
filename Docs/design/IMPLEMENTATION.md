# PairSync browser

The [light browser](../browser-light.png), [dark browser](../../pairsync.jpg), [mode comparison](../comparison-light.png) and [review](../preview-light.png) show the SwiftUI views. The exported design study can be unpacked here for comparison. It predates the final controls and view sizes.

## Layout

Keep the two file panes equal. The center of the direction switch sits on their divider. Changing modes, switching direction or holding Option leaves the controls in place. The role labels, Preview arrow and review endpoints all describe the same transfer. The default is Update, left to right.

| View size | Row height | Filename | Full rows at 1224 × 760 |
| --- | ---: | ---: | ---: |
| Small | 24 pt | 12 pt | 19 |
| Medium | 29 pt | 13 pt | 14 |
| Large (default) | 35 pt | 14 pt | 10 |

Use `BrowserSize` for measurements. Size changes preserve selection in both panes. Reviews, confirmation sheets and warnings keep their text size. Check the browser at its 920 × 520 minimum and at the default size in light and dark appearances.

## Navigation

Keep the last complete folder visible during reads. Block operations on those rows immediately. A fast open should jump directly from the old folder to the new one. A slower read adds a small progress indicator after 150 ms. Never dim or blank the file list for a pending read. After a failure, identify the attempted folder and offer Retry or Back. A superseded request must leave the current display untouched.

`ViewTests.testOpeningFolderPreservesTheDisplayedFrameUntilTheListingArrives` compares pixels within one window before, during and after a directory change. `RemoteTests.testSlowSSHShowsOnlyTheCurrentRequestAndBlocksStaleActions` exercises the delayed indicator and request cancellation over SSH.

## Actions

Choosing Mirror, Update or a direction only changes the selection. The blue button previews. Option changes the label and color, but the click itself must carry the modifier. The named accessibility action offers the same quick transfer. Both paths require a separate whole-folder decision for an empty selection and a review before deletions or type replacements.

The packaged window test checks focus after canceling both a direct preview and a quick Mirror that requires review. It also verifies that the destination stays unchanged after cancellation.
