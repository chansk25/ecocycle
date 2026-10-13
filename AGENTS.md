# Project data contract

- Before changing Supabase tables, Dart models, or persistence code, check `supabase/data_dictionary_contract.md` against Project 1 section 4.2.2.
- Every implemented entity must retain every attribute listed for that entity. Report any additional attribute to the project owner; do not silently omit or rename a dictionary attribute. When implementation names differ, document the mapping.
- `user.password_hash` belongs to Supabase Auth (`auth.users.encrypted_password`), never to the public profile or Flutter client.
- The existing `supabase/schema.sql` predates the dictionary; do not treat it as complete or canonical for later modules.
