# Project data contract

- Before changing Supabase tables, Dart models, or persistence code, check `supabase/data_dictionary_contract.md` against Project 1 section 4.2.2.
- Every implemented entity must retain every attribute listed for that entity. Report any additional attribute to the project owner; do not silently omit or rename a dictionary attribute. When implementation names differ, document the mapping.
- `user.password_hash` belongs to Supabase Auth (`auth.users.encrypted_password`), never to the public profile or Flutter client.
- The existing `supabase/schema.sql` predates the dictionary; do not treat it as complete or canonical for later modules.

## Preview and screenshot storage

- Store all generated presentation HTML, UI screenshots, contact sheets, document renders, and standalone preview builds outside this repository, in `F:/StudioProjects1/EcoCycle_Local_Artifacts/` (the sibling `../EcoCycle_Local_Artifacts/` directory).
- Use a descriptive task/date subfolder in that external directory for future previews and screenshots requested by the project owner. Return links to the external files.
- Update preview generators to write directly to the external directory. Do not recreate previews under `artifacts/`, `build/`, or `tool/qa/results/`.
- Preserve application resources: marketplace product assets, launcher icons, `web/index.html`, and `supabase/templates/*.html` are runtime files, not presentation previews. The few images under `docs/screenshots/` are shown by `README.md` and stay in the repository; keep that folder to the files the README links.
- Final report documents, schema data, source code, and test scripts may remain in the repository. Moving previews does not authorize rewriting Git history or pushing commits.
