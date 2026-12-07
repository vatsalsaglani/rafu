# Changelog

This file lists the changes in each version of Rafu that a user can see.
The format follows Keep a Changelog. Older versions are on the GitHub Releases page.

## [Unreleased]

### Added

- Rafu updates itself. It looks for a new version one time each day. It installs an update only after you click Install.
- The update window shows the changes in the new version.
- The status bar shows "Update available" when you did not install a new version. Click it to see the update.
- Rafu is signed and notarized by Apple. You do not remove the quarantine flag by hand.
- Every installed agent, also Antigravity, can start on an Ensemble from the Agents list, the board's Add menu, the menu bar and the command palette. You can also drag an agent to the board.

### Changed

- This is the first signed version. macOS can ask for the permissions of Rafu again one time.
- Version 0.1.30-beta cannot update itself. Download this version by hand one time.

### Fixed

- Codex installed with npm connects in an Ensemble.
- The Deliver button works for an Antigravity agent that you started with `agy` in a terminal, also before its first turn.
- The `rafu` command in the terminal and the Antigravity tools continue to work after Rafu moves to the Applications folder.

## [0.1.30-beta] - 2026-12-05

### Added

- Antigravity agents get Ensemble messages when a turn ends. An idle agent gets a message with the Deliver button or, if you turn it on, with a typed line.
- Settings has a Permissions pane. It shows Accessibility, Screen Recording, Automation, Microphone and System Audio. A guide helps you add Rafu to a list in System Settings.
- After an update, Rafu shows the agents that you must connect again.
- Rafu offers to move itself to your Applications folder when it runs from Downloads or the Desktop.
- The app icon of a beta version has a BETA ribbon.
