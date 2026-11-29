# Mac reference journeys

Wispr Flow 1.6.1583 is the installed target. This map records the vendor's published desktop behavior, retrieved on 23 November 2026. The articles do not identify that build. Access to its installed window was denied. Each row describes a candidate acceptance test, with no claim that a live reference test passed. Some account settings affect which screens are available.

| Feature | How to reach it | What I see | What changes | Evidence | Rebuild status |
|---|---|---|---|---|---|
| First launch and sign-in | Open Flow from Applications, choose browser sign-in, complete the browser handoff | Menu-bar icon, identity provider picker, link back to Flow | User can continue setup. Expired attempts offer retry. | D1 | Reference test blocked |
| Setup branches | Welcome → product choice | Dictation, Notetaker, or both where eligible. Continue requires a selection. | Dictation adds typing questions and practice. Meetings can add calendar and optional connections. | D2 | Reference test blocked |
| Setup permission gates | Privacy → Permissions → Allow | Separate Microphone and Accessibility cards. Continue appears once both grants are detected. | Returning from System Settings triggers another check. Timeouts allow retry. | D1, D2 | Reference test blocked |
| Microphone test | Speak during setup or choose a different input | Missing, busy, unavailable or denied device gives a recovery action | Refresh, select input, open System Settings or restart according to the error | D1 | Reference test blocked |
| Shortcut, languages, practice | Test the listed keys → select languages → dictate in the exercise | Editable shortcut and skippable practice. Order can vary. | Hub opens on completion. Reopening during onboarding resumes the first unfinished step. | D1 | Reference test blocked |
| Push-to-talk | Focus an external text field → hold Fn → speak → release | Recording then processing. The final text appears in the destination focused at release. | Esc discards insertion. A short tap alone does not paste. Keyboards without Apple Fn default to Ctrl+Option. | D3 | Reference test blocked |
| Hands-free | Fn+Space or two quick taps of the dictation key | Active bar with Stop and Cancel controls | Stop inserts, Esc cancels. A second hands-free press within 500 ms cancels. | D4 | Reference test blocked |
| Failure and recovery | Record while offline or focus an unsuitable destination | A connection warning, failed entry or paste recovery card | Offline capture can retain audio. Retry requires retained audio. Copy can recover a completed transcript when insertion fails. | D4, D5 | Reference test blocked |
| Last result | Focus a field, press and release Ctrl+Cmd+V | The latest available result appears | Ctrl+Cmd+C copies. Retrying a failed entry can involve service processing. | D5 | Reference test blocked |
| Home and history | Menu-bar icon → Open Wispr Flow → Home | Dated transcript groups, search, word totals and shortcut | Hover reveals actions. Enter copies a successful focused row. Arrows move through results. | D6, D7 | Reference test blocked |
| History advanced actions | Home → a finished row → More | Undo AI edit can be available when edited text differs | Restores original text for copying. Failed recordings have separate eligibility rules for recovery. | D7, D8 | Reference test blocked |
| Dictionary | Dictionary → Add new → enter a word → Add word | New item in the list. Editing a replacement offers source and corrected spelling. | Saved custom vocabulary applies during future dictations. Return submits a word. | D9, D10 | Reference test blocked |
| Snippets | Snippets → Add new → enter spoken trigger and expansion → Add snippet | Two text fields, saved row | Dictating the trigger expands the text. Trigger is trimmed. Collisions with words or snippets block save. Cmd+Return submits. | D9, D11 | Reference test blocked |
| List interaction | Open either vocabulary page → select tab or search | All, Personal, team scope. Search finds substrings case-insensitively. Empty list differs from empty search. | Left/right changes tabs. Cmd+F or / searches. Cmd+N or c adds. j/k moves focus and Enter edits. Shortcuts pause in dialogs and text fields. | D7, D9 | Reference test blocked |
| Sort, selection, team | Sort menu, click row, Cmd-click or Shift-click more rows | Dictionary adds star ordering. Bulk tools replace search. Some shared commands depend on account membership. | Sort applies across these pages. Confirm bulk deletion. Shared data can refresh. | D9 | Reference test blocked |
| Style | Style → start personalization → choose each category → Done | Personal, Work, Email, Other. Formal is the desktop default. | Card choices save immediately. Personal permits very casual. Other categories offer Excited. | D12 | Reference test blocked |
| General settings | Settings or Cmd+, → General | Shortcut editor, microphone, languages | Rebind keys or choose inputs and languages. Esc can abandon a binding. | D6, D13 | Reference test blocked |
| System, account, privacy | Settings → System, Account, Data & Privacy, Plans and Billing | Dock/Flow Bar visibility, launch options, identity, storage and plan controls | Settings can change desktop visibility. Name edits change greeting. Sign-out uses confirmation. | D6 | Reference test blocked |
| Menu bar and help | Click Mac menu icon, or Help at sidebar bottom | Open Hub, help, support. Help → Shortcuts opens the binding dialog. | Help center opens browser. Support opens a form. | D6, D13 | Reference test blocked |
| Scratchpad | Sidebar → Scratchpad → plus | Tabbed editor for drafts, optional title, mic and close controls | Text autosaves. Empty untitled tabs make no record. OS close hides tabs. Cmd+T adds a tab and Cmd+W closes it. | D14 | Reference test blocked |
| Meeting workspace | Sidebar → Notetaker → new or past meeting | My thoughts, Summary, Transcript. Some recordings need system audio and microphone. | Edits save. One editor owns a meeting at a time. Closing the notepad can leave recording active. | D15, D16 | Account availability and reference test unknown |
| Command Mode | Enable in Settings → Experimental on an eligible plan → select text → hold Fn+Ctrl | Spoken editing instruction; completion can replace selection or insert at cursor | Esc cancels. A search command can open the browser. | D17 | Entitlement and reference test unknown |

## Runtime questions still open

The installed build's complete menu hierarchy, right-click targets, onboarding branch, theme, plan, entitlement flags, animation timings, geometry, error wording and restart persistence require an accessible reference session. Device settings and account data were left as found. No service internals were examined. The docs establish the public service boundary of speech and contextual preferences in, and formatted text or recovery status out. They do not identify a model, network transport, queue implementation or server topology.

## Public sources

- D1 [Set up your first dictation](https://docs.wisprflow.ai/articles/3152211871-setup-guide)
- D2 [Product-specific onboarding](https://docs.wisprflow.ai/articles/5926242953-product-aware-onboarding-choosing-dictation-notetaker-or-both-macos)
- D3 [First dictation](https://docs.wisprflow.ai/articles/6409258247-starting-your-first-dictation)
- D4 [Hands-free and connection handling](https://docs.wisprflow.ai/articles/6391241694-use-flow-hands-free)
- D5 [Paste recovery](https://docs.wisprflow.ai/articles/7971211038-fix-text-not-pasting-after-dictation)
- D6 [Desktop navigation](https://docs.wisprflow.ai/articles/5096240724-navigating-the-wispr-flow-app-desktop-ios-and-android)
- D7 [Keyboard behavior](https://docs.wisprflow.ai/articles/3941699399-keyboard-and-screen-reader-accessibility-in-wispr-flow)
- D8 [Smart formatting and backtrack](https://docs.wisprflow.ai/articles/5373093536-How-do-I-use-Smart-Formatting-%26-Backtrack)
- D9 [Desktop vocabulary lists](https://docs.wisprflow.ai/articles/9639977157-view-shared-dictionary-words-and-snippets-in-the-admin-portal)
- D10 [Dictionary](https://docs.wisprflow.ai/articles/4052411709-teach-flow-your-words-with-the-dictionary)
- D11 [Snippets](https://docs.wisprflow.ai/articles/5784437944-create-and-use-snippets)
- D12 [Writing styles](https://docs.wisprflow.ai/articles/2368263928-how-to-setup-flow-styles)
- D13 [Shortcut editor](https://docs.wisprflow.ai/articles/2612050838-Supported-%26-Unsupported-Keyboard-Hotkey-Shortcuts)
- D14 [Scratchpad](https://docs.wisprflow.ai/articles/9618237082-Using-the-Scratchpad-to-save-and-edit-notes)
- D15 [Meeting editor](https://docs.wisprflow.ai/articles/9406970664-Meeting-notes-and-the-editor-in-Notetaker)
- D16 [Meeting workspace](https://docs.wisprflow.ai/articles/9247277218-the-notetaker-hub-your-meetings-in-one-place-beta)
- D17 [Command Mode](https://docs.wisprflow.ai/articles/4816967992-how-to-use-command-mode)
