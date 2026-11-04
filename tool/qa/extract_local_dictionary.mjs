import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import { readFile, writeFile } from 'node:fs/promises';
const root = new URL('../../',import.meta.url);
const db = new PGlite({extensions:{pgcrypto}});
try {
  await db.exec(await readFile(new URL('bootstrap.sql',import.meta.url),'utf8'));
  const harness = await readFile(new URL('database_test.mjs',import.meta.url),'utf8');
  const names = [...harness.match(/const migrations = \[([\s\S]*?)\];/)[1].matchAll(/'([^']+\.sql)'/g)].map(x=>x[1]);
  const applied = [...names,'feedback_security_20261102.sql','marketplace_feedback_20261102.sql','notification_email_20261102.sql','collector_timetable_20261102.sql'];
  for(const name of applied) {
    await db.exec(await readFile(new URL(`supabase/${name}`,root),'utf8'));
  }
  const result = (await db.query(await readFile(new URL('dictionary_snapshot.sql',import.meta.url),'utf8'))).rows[0].dictionary_snapshot;
  result.source = 'Local SQL composed in disposable PGlite; auth.users is a platform fixture';
  result.migrations = applied;
  await writeFile(new URL('artifacts/data-dictionary-2026-11-02/source/local_schema.json',root),JSON.stringify(result,null,2));
  console.log(`Extracted ${result.tables.length} tables from ${applied.length} migrations`);
}finally{await db.close();}
