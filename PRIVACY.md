# SLoot privacy notice (draft for maintainer review)

This draft describes behavior verified in the current installer source, mod reporting module and receiver implementation. It is not a statement that all hosting/privacy arrangements have been audited. Before adopting it as the project's privacy policy, the maintainer must finalize the retention schedule, the responsible contact and the process for accessing or deleting submitted reports.

## Local installation and mod

The replacement installer performs local file operations only, and does not send telemetry, use a network, scan running processes or access the registry. It creates a separate backup during an update or removal. It does not start the game. The mod stores settings locally, including language and menu hotkey.

During normal mod operation, diagnostic information may be saved locally in the installed mod directory. The diagnostic module records mod name and version, schema number, UTC timestamps, up to 30 recent internal operation labels, status markers, sanitized Lua filename/line error signatures, and pending operations that may indicate an interrupted action. It creates a local HTML form and may retain a separate previous interrupted report. An interrupted action does not by itself prove a game crash. The module does not automatically collect save games, passwords, hardware identifiers or full crash dumps. Local report files can be reviewed and removed by the user with the game closed.

## Voluntary report submission

No diagnostic report is sent automatically. If you choose to open the report HTML file, inspect its contents and confirm consent, the form sends the report text, optional comment and consent selection by HTTPS to [the Windeo bug report receiver](https://windeo.pro/stalker-mod-bug-report/index.php). Do not add names, passwords, private file paths, account information or other sensitive personal details to the report or comment.

The receiver accepts text only, not binary attachments. Its application record stores a generated report ID, receipt timestamp, mod name/version, and the submitted report and comment. Its code does not add IP addresses or browser metadata to application records. Ordinary web hosting logs may separately contain information such as IP addresses and browser details. The current hosting log retention and access arrangements have not been independently verified.

Submitted reports are used to diagnose and resolve mod problems. They are stored in the receiver's private application storage rather than publicly displayed. No promise of a specific deletion time, permanent erasure, or exclusive access is made. The project still needs a defined retention policy and a private report-related contact/deletion request process before adopting this notice. For now, keep the generated report ID and ask the project maintainer for a private channel via the project's official publication page; do not post report contents publicly.

## Other software and services

UE4SS is a separately installed dependency, not included in this installer. GitHub, Nexus Mods, ModDB, UE4SS and the game/its distribution platform may have their own privacy policies and practices. This notice covers only SLoot and its voluntary reporting implementation, not those services.
