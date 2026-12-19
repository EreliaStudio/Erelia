# In-game Content Studio shell and workspaces

Status: implemented by ERE-86 (revision 1). The Content Studio is entered from the normal game menu, runs inside the client without starting a server, and returns to the game menu when closed. The old standalone Content Creator distribution and legacy Studio UI are not part of the product flow.

## Lifecycle

- `account_menu.gd` exposes **Content Studio** without requiring sign-in and emits `studio_requested`. While the Studio is open, the menu is hidden and its process and window-close handling are suspended.
- `bootstrap.gd` creates `StudioApp` as a sibling of the menu. On `StudioApp.closed`, it frees the Studio and resumes the menu with its previous state.
- `StudioApp` releases pointer input and returns to the menu after the dirty-change guard; the hidden menu never handles the Studio's close request.

## Isolated workspaces

- `StudioWorkspace` manages directories under `user://content-studio/workspaces/<id>`. Workspace IDs follow the shared asset ID rule.
- Creation copies the bundled read-only content into a temporary staging directory, creates all content folders, and renames the staging directory atomically. Duplicate IDs, invalid IDs and copy failures leave no partial workspace and never overwrite existing files.
- Opening accepts only managed workspace directories containing the required shape, voxel and prefab folders. The Studio never writes to `res://content`, installed runtime content or live server saves.
- The workspace selector lists persisted workspaces and reopens them across Studio sessions. A new workspace modal shows validation errors inline without closing the draft.

## Shared frame and page contract

- `StudioPage` is the base contract for authoring pages: page identity/group, workspace open, dependency refresh, dirty state, undo/redo, validate/save, and activation/deactivation for focus and input ownership. Pages own their documents and presentation; document operations remain in page-specific models.
- `StudioShell` owns the top bar, grouped navigation (`build`, `generate`, `actors`, `other`), workspace selector, status bar, modal host and dirty-change confirmation. It delegates Undo, Redo, Validate and Save to the active page and keeps all registered pages alive so drafts, selections, cameras and histories survive tab changes.
- `StudioPageLayout` provides the per-tab library / canvas / inspector / bottom-strip frame. At widths below 1280 logical pixels it switches to mutually exclusive library and inspector drawers with a blocking scrim, preserving the child controls rather than recreating them.
- Modals call `deactivate()` on the active page before opening and `activate()` on close, so the page (and its layout input) cannot receive leaked pointer or keyboard input. Escape closes an active compact drawer; scrim clicks close it without reaching the canvas.

## Verification

- `python3 tests/run_studio_shell.py <godot>` runs workspace atomicity, workspace reopen, page state preservation, action delegation, dirty guards, modal lifecycle, compact drawer exclusivity and menu signal tests.
- `xvfb-run -a godot --path . --audio-driver Dummy --script tests/studio_shell_capture.gd` captures the normal game menu entry, workspace creation modal, opened workspace, compact 960×640 shell, menu return and workspace reopen from the actual runtime.
