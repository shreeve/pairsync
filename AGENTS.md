# PairSync

## Keyboard focus

Use `:focus-visible` behavior throughout the app. Hide focus rings after mouse clicks, show a subtle outline for keyboard navigation, and preserve keyboard focus and accessibility.

- Leave focus indicators off until the user enables **Settings → General → Show keyboard focus**. Remember the choice across launches.
- Use the same rule in windows, sheets, dialogs, and file lists. When enabled, show a thin outline that follows the control’s shape. Hide it on pointer input, including when a sheet closes and focus returns to its opener.
- Change only the visual indicator. Preserve tab order, keyboard shortcuts, focus restoration, VoiceOver, text carets, and selected rows. Leave macOS keyboard and accessibility settings alone.
- Test with keyboard navigation enabled. Check both preference states, Tab and Shift-Tab, pane navigation, mouse clicks, and dismissal of Settings. Verify that the preference persists after relaunch.
