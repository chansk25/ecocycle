from pathlib import Path
import json, re, hashlib, html
from datetime import datetime, timezone, timedelta
from collections import Counter
from docx import Document
from docx.shared import Inches, Pt, RGBColor
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.enum.table import WD_TABLE_ALIGNMENT, WD_CELL_VERTICAL_ALIGNMENT
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from dictionary_descriptions import PURPOSE, NOTES, COMMON, DETAIL

ROOT=Path(__file__).resolve().parents[2]
OUT=ROOT/'artifacts/data-dictionary-2026-11-02'
PREVIEW=ROOT.parent/'EcoCycle_Local_Artifacts'/OUT.name
SRC=OUT/'source'
cloud=json.loads((SRC/'cloud_schema.json').read_text(encoding='utf-8'))
local=json.loads((SRC/'local_schema.json').read_text(encoding='utf-8'))
original=json.loads((SRC/'report_all_tables.json').read_text(encoding='utf-8'))[11:]
contract=(ROOT/'supabase/data_dictionary_contract.md').read_text(encoding='utf-8').split('## Current Supabase mapping')[0]
required=[(n,attrs.split(', ')) for n,attrs in re.findall(r'^\| ([a-z_]+) \| (.+) \|$',contract,re.M)]
assert len(required)==20 and len(original)==20
baseline={name:{r[0]:dict(zip(['name','type','length','format','default','constraint','description'],r)) for r in rows[1:]} for (name,_),rows in zip(required,original)}
for name,attrs in required: assert set(attrs)==set(baseline[name]),name
cmap={f"{t['schema']}.{t['name']}":t for t in cloud['tables']}
lmap={f"{t['schema']}.{t['name']}":t for t in local['tables']}
user_map={'user_id':('public.profiles','id'),'full_name':('public.profiles','display_name'),'email':('public.profiles','email'),'password_hash':('auth.users','encrypted_password'),'phone_no':('public.profiles','phone'),'address':('public.profiles','address'),'user_type':('public.profiles','role'),'status':('public.profiles','status'),'created_at':('public.profiles','created_at')}
missing=[]; coverage=[]
for name,attrs in required:
    deployed=name=='user' or f'public.{name}' in cmap
    checks=[]
    for attr in attrs:
        table,column=user_map[attr] if name=='user' else (f'public.{name}',attr)
        exists=table in cmap and any(c['name']==column for c in cmap[table]['columns'])
        checks.append(dict(attribute=attr,table=table,column=column,deployed=exists))
        if deployed and not exists: missing.append(f'{name}.{attr}')
    coverage.append(dict(entity=name,original_attributes=len(attrs),status='Deployed' if deployed else 'Original design only',checks=checks))
assert not missing,missing

def human(s): return s.replace('_',' ').strip().capitalize()
def description(table,c):
    name=c['name']
    if name in DETAIL.get(table,{}): return DETAIL[table][name]
    if name in COMMON: return COMMON[name]
    if name in baseline.get(table,{}): return baseline[table][name]['description']
    if c.get('comment'): return c['comment']
    if name.endswith('_id'): return f'Unique identifier for the {human(table).lower()} record.'
    raise ValueError(f'Missing field description: {table}.{name}')

def fmt_type(t):
    return (t.replace('character varying','varchar').replace('timestamp with time zone','timestamptz')
        .replace('timestamp without time zone','timestamp').replace('double precision','float8').replace('character(','char('))

def row_for(t,c,original_entity=None,logical=None):
    keys=[]
    for k in t['constraints']:
        if c['name'] not in (k.get('columns') or []): continue
        if k['kind']=='p': keys.append('PK' if len(k['columns'])==1 else 'Composite PK')
        if k['kind']=='u': keys.append('UNIQUE' if len(k['columns'])==1 else 'Composite UNIQUE')
        if k['kind']=='f':
            targets=', '.join(k.get('target_columns') or [])
            keys.append(f"FK → {k['target_schema']}.{k['target_table']}({targets})")
    origin='P1' if (logical or c['name']) in baseline.get(original_entity or t['name'],{}) else ('Platform' if t['schema']=='auth' else 'Added')
    return dict(name=logical or c['name'],physical=f"{t['schema']}.{t['name']}.{c['name']}",type=c['type'],nullable=c['nullable'],default=c['default'],generated=c.get('generated') or '',identity=c.get('identity') or '',keys=keys,description=description(t['name'],c),origin=origin)

def deployed_entity(t,original_entity=None):
    n=original_entity or t['name']
    e=dict(name=n,physical=f"{t['schema']}.{t['name']}",status='Cloud verified',purpose=PURPOSE[t['name']],note=NOTES.get(t['name'],''),rls=t['rls'],constraints=t['constraints'],indexes=t['indexes'],rows=[])
    if n=='user':
        used=set()
        for logical,(table,column) in user_map.items():
            parent=cmap[table]; c=next(c for c in parent['columns'] if c['name']==column)
            e['rows'].append(row_for(parent,c,'user',logical))
            if table=='public.profiles':used.add(column)
        e['rows'] += [row_for(t,c,'user') for c in t['columns'] if c['name'] not in used]
    else:e['rows']=[row_for(t,c,n) for c in t['columns']]
    return e

entities=[]
for name,attrs in required:
    physical='public.profiles' if name=='user' else f'public.{name}'
    if physical in cmap: e=deployed_entity(cmap[physical],name)
    else:
        rows=[]
        for a in attrs:
            b=baseline[name][a]
            typ=b['type']+('('+b['length']+')' if b['length'] not in ('N/A','','65535','11') else '')
            rows.append(dict(name=a,physical=f'{name}.{a} (planned)',type=typ,nullable='NOT NULL' not in b['constraint'],default=b['default'],generated='',identity='',keys=[b['constraint']],description=b['description'],origin='P1',original_format=b['format'],original_length=b['length']))
        e=dict(name=name,physical=f'public.{name} (planned)',status='Original design only',purpose=f'Original Project 1 {human(name).lower()} entity retained for the planned Smart Bin or Reward module.',note='No matching deployed table or current local CREATE TABLE definition was found. Types, lengths, formats, defaults and constraints below retain the original report design. AUTO_GENERATED is a design label, not a verified PostgreSQL default. Final UUID and foreign-key compatibility must be reconciled before implementation.',rls=None,constraints=[],indexes=[],rows=rows)
    e['section']='Original report entities';entities.append(e)
used={'public.profiles'}|{f'public.{n}' for n,_ in required}
for t in cloud['tables']:
    key=f"{t['schema']}.{t['name']}"
    if key in used or t['schema']!='public':continue
    e=deployed_entity(t);e['section']='Additional implemented entities';entities.append(e)
for t in cloud['tables']:
    if t['schema']!='private':continue
    e=deployed_entity(t);e['section']='Private support tables';entities.append(e)
for key in sorted(lmap.keys()-cmap.keys()):
    t=lmap[key];e=deployed_entity(t);e['status']='Local legacy only';e['section']='Legacy prototype definitions';entities.append(e)
t=cmap['auth.users'];e=deployed_entity(t);e['section']='Supabase managed authentication';entities.append(e)
for i,e in enumerate(entities,1):e['number']=i

source_files=[]
declared=set()
for p in sorted((ROOT/'supabase').rglob('*.sql')):
    text=p.read_text(encoding='utf-8-sig')
    names=re.findall(r'create\s+table\s+(?:if\s+not\s+exists\s+)?([a-z_]+\.[a-z_]+)',text,re.I)
    declared.update(names)
    source_files.append(dict(path=str(p.relative_to(ROOT)),sha256=hashlib.sha256(p.read_bytes()).hexdigest(),declared_tables=names,applied_in_local_composition=p.name in local['migrations']))
assert not (declared-set(cmap)-set(lmap)),declared-set(cmap)-set(lmap)
differences=[]
for key in sorted(cmap.keys()&lmap.keys()):
    if key.startswith('auth.'):continue
    a,b=cmap[key],lmap[key]
    assert a['columns']==b['columns'],f'Column mismatch {key}'
    # PostgreSQL 18 reports NOT NULL in pg_constraint; cloud PG17 uses attnotnull.
    # Column nullability is compared above, so exclude the version-only encoding.
    ad={k['name']:k['definition'] for k in a['constraints'] if k['kind']!='n'}
    bd={k['name']:k['definition'] for k in b['constraints'] if k['kind']!='n'}
    if ad!=bd:differences.append(dict(table=key,cloud=ad,local=bd))
summary=dict(snapshot_date='2026-11-02',timezone='Asia/Kuala_Lumpur',project_ref='knhzluuoldxpvipzdmdr',cloud_application_tables=sum(t['schema']!='auth' for t in cloud['tables']),cloud_application_columns=sum(len(t['columns']) for t in cloud['tables'] if t['schema']!='auth'),auth_users_columns=len(cmap['auth.users']['columns']),original_entities=len(required),original_attributes=sum(len(a) for _,a in required),planned_original_entities=sum(x['status']=='Original design only' for x in entities),legacy_local_only=sorted(lmap.keys()-cmap.keys()),missing_implemented_original_attributes=missing,column_differences=[],constraint_differences=differences,sql_files_inspected=len(source_files),local_migrations_composed=len(local['migrations']))
payload=dict(summary=summary,original_coverage=coverage,entities=entities,enums=cloud['enums'],source_files=source_files,scope_exclusions=['No business-record rows or secret values','Supabase system schemas other than the relevant auth.users structure','Indexes, policies and functions are metadata, not additional entity attributes; full snapshot preserved in source/cloud_schema.json'])
(OUT/'EcoCycle_Complete_Data_Dictionary.json').write_text(json.dumps(payload,ensure_ascii=False,indent=2),encoding='utf-8')
(OUT/'qa/coverage.json').write_text(json.dumps(summary,indent=2),encoding='utf-8')

doc=Document()
sec=doc.sections[0];sec.page_width=Inches(8.5);sec.page_height=Inches(11)
sec.top_margin=Inches(.62);sec.bottom_margin=Inches(.62);sec.left_margin=Inches(.65);sec.right_margin=Inches(.65)
sec.header_distance=Inches(.25);sec.footer_distance=Inches(.25)
styles=doc.styles
for name in ['Normal','Title','Subtitle','Heading 1','Heading 2','Heading 3']:
    styles[name].font.name='Calibri';styles[name].font.color.rgb=RGBColor(0,0,0)
styles['Normal'].font.size=Pt(11)
styles['Normal'].paragraph_format.space_after=Pt(6)
styles['Normal'].paragraph_format.line_spacing=1.08
styles['Title'].font.size=Pt(27)
styles['Heading 1'].font.size=Pt(18);styles['Heading 1'].paragraph_format.space_before=Pt(18)
styles['Heading 2'].font.size=Pt(14);styles['Heading 2'].paragraph_format.space_before=Pt(14)
styles['Heading 3'].font.size=Pt(11)
for n in ['Heading 1','Heading 2','Heading 3']:styles[n].paragraph_format.keep_with_next=True
header=sec.header.paragraphs[0];header.text='ECOCYCLE   |   FYP2 DATA DICTIONARY';header.runs[0].font.size=Pt(9)
footer=sec.footer.paragraphs[0];footer.alignment=WD_ALIGN_PARAGRAPH.RIGHT
footer.add_run('2 November 2026   |   Page ').font.size=Pt(9)
field=OxmlElement('w:fldSimple');field.set(qn('w:instr'),'PAGE');footer._p.append(field)

def para(text,style=None):
    p=doc.add_paragraph(text,style);return p

def table(headers,rows,widths):
    t=doc.add_table(rows=1,cols=len(headers));t.alignment=WD_TABLE_ALIGNMENT.CENTER;t.autofit=False
    for c,w in zip(t.columns,widths):c.width=Inches(w)
    pr=t._tbl.tblPr
    borders=OxmlElement('w:tblBorders')
    for tag in ['top','left','bottom','right','insideH','insideV']:
        x=OxmlElement('w:'+tag);x.set(qn('w:val'),'single');x.set(qn('w:sz'),'5');x.set(qn('w:color'),'D9D9D9');borders.append(x)
    pr.append(borders)
    margins=OxmlElement('w:tblCellMar')
    for tag,v in [('top','85'),('bottom','85'),('left','105'),('right','105')]:
        x=OxmlElement('w:'+tag);x.set(qn('w:w'),v);x.set(qn('w:type'),'dxa');margins.append(x)
    pr.append(margins)
    for i,text in enumerate(headers):t.rows[0].cells[i].text=text
    repeat=OxmlElement('w:tblHeader');t.rows[0]._tr.get_or_add_trPr().append(repeat)
    for row in rows:
        cells=t.add_row().cells
        for i,value in enumerate(row):cells[i].text=str(value)
    for ri,row in enumerate(t.rows):
        no_split=OxmlElement('w:cantSplit');row._tr.get_or_add_trPr().append(no_split)
        for ci,cell in enumerate(row.cells):
            cell.width=Inches(widths[ci]);cell.vertical_alignment=WD_CELL_VERTICAL_ALIGNMENT.CENTER
            shade=OxmlElement('w:shd');shade.set(qn('w:fill'),'253C4B' if ri==0 else ('F3F6F8' if ri%2==0 else 'FFFFFF'));cell._tc.get_or_add_tcPr().append(shade)
            for p in cell.paragraphs:
                p.paragraph_format.space_after=Pt(1);p.paragraph_format.line_spacing=1.04
                p.paragraph_format.keep_with_next=(ri<2)
                for r in p.runs:r.font.size=Pt(10.5);r.bold=(ri==0);r.font.color.rgb=RGBColor(255,255,255) if ri==0 else RGBColor(0,0,0)
    doc.add_paragraph().paragraph_format.space_after=Pt(0)
    return t

para('EcoCycle Complete Data Dictionary','Title')
para('FYP2 consolidated database and original design reference','Subtitle')
para('Verified against the connected Supabase project and the current repository on 2 November 2026. All original Project 1 section 4.2.2 entities and 133 original attribute names are retained through direct fields, explicit mappings or clearly labelled planned definitions.')
para('Scope and verification','Heading 1')
para(f'The current cloud schema contains {summary["cloud_application_tables"]} application and support tables with {summary["cloud_application_columns"]} columns, plus the Supabase-managed auth.users structure. The local composition of {summary["local_migrations_composed"]} migrations matches every deployed application column. The repository inspection covers {summary["sql_files_inspected"]} SQL files, including modifications saved by other development tools.')
para('Seven original Smart Bin and Reward entities remain design-only definitions. Two legacy prototype tables exist only in schema.sql. Cloud existence confirms table structure, not completion of every application workflow. No customer records, order records, stored password hashes, tokens, API keys or SMTP credentials were exported.')
para('Reading the tables','Heading 2')
para('P1 marks an original report attribute; Added marks an implementation addition; Platform marks a Supabase-managed field. Required means NOT NULL; Nullable permits SQL NULL. No default means no database default expression. UUID replaces the original conceptual VARCHAR identifiers in implemented entities. VARCHAR length and NUMERIC precision appear in the type. PostgreSQL TEXT has no declared character limit unless a CHECK constraint imposes a limit.')
para('Timestamptz stores an absolute timestamp; application display uses Asia/Kuala_Lumpur. Monetary amounts are in Malaysian ringgit unless a field explicitly states otherwise. JSONB stores structured answers or snapshots; nested JSON keys are not separate table columns. CHECK constraints, foreign-key rules and unique indexes appear below the related field table. Application RPC validation can impose additional workflow rules.')
para('Original entity coverage','Heading 2')
table(['Original entity','Fields','Current status'],[[c['entity'],c['original_attributes'],c['status']] for c in coverage],[2.45,.65,4.1])
para('User field mapping','Heading 2')
table(['Original User attribute','Current physical field'],[[a,f'{t}.{c}'] for a,(t,c) in user_map.items()],[2.1,5.1])
para('Supabase Auth maintains salted password hashes. The column name encrypted_password does not indicate reversible password encryption. No public.password_hash column is required. Shared profile aliases remain documented rather than silently removing original report attributes.')
para('Implementation differences requiring report updates','Heading 2')
para('The current implementation uses UUID identifiers, controlled PostgreSQL types and the deployed status values shown below. The original planned Smart Bin and Reward type specifications remain unchanged because deployment has not occurred. Future implementation must reconcile customer_id and other foreign-key types with the deployed UUID keys.')
para('The original latest-position-only tracking description is obsolete: pickup_tracking stores the latest location and pickup_tracking_point stores journey samples. stock_quantity remains in the database although the customer product page hides Stock. The current numeric estimate flow retains manual_review only as a permitted legacy database state.')

section=None
for e in entities:
    if section!=e['section']:
        section=e['section'];para(section,'Heading 1')
    para(f'{e["number"]} '+e['name'].replace('_',' ').title(),'Heading 2')
    meta=para(f"Physical location: {e['physical']}    |    Status: {e['status']}" )
    meta.paragraph_format.keep_with_next=True
    para(e['purpose']).paragraph_format.keep_with_next=True
    if e['note']:para(e['note']).paragraph_format.keep_with_next=True
    if e['rls'] is not None:para('Row level security: '+('enabled.' if e['rls'] else 'not enabled; private-schema permissions or trusted access controls apply as implemented.')).paragraph_format.keep_with_next=True
    rows=[]
    for r in e['rows']:
        physical_name=r['physical'].split('.')[-1]
        label=r['name']+'\n'+r['origin']
        if e['name']=='user' and (physical_name!=r['name'] or r['name']=='password_hash'):
            label+='\nDB: '+(r['physical'] if r['name']=='password_hash' else physical_name)
        typ=fmt_type(r['type'])+'\n'+('Nullable' if r['nullable'] else 'Required')
        default='No default' if r['default'] is None else str(r['default'])
        default=default.replace('::character varying','').replace('::text','').replace('::numeric','')
        if r['generated']:default='Generated: '+default
        if r['identity']:default+='\nIdentity'
        key='\n'.join(r['keys'])
        info=r['description']
        if r.get('original_format'):info+='\nOriginal format: '+r['original_format']+'.'
        if r.get('original_length'):info+=' Original length: '+r['original_length']+'.'
        rows.append([label,typ,default+('\n'+key if key else ''),info])
    table(['Field and origin','Type and null','Default and key','Description'],rows,[1.55,1.05,1.75,2.85])
    constraints=[k for k in e['constraints'] if k['kind'] in ('p','u','f','c')]
    if constraints:
        para('Database constraints','Heading 3')
        for k in constraints:
            p=para(k['definition'])
            p.paragraph_format.space_after=Pt(4)
            for r in p.runs:r.font.size=Pt(9.5)
    # Non-PK unique indexes can enforce conditions not represented by constraints.
    known={k['name'] for k in constraints if k['kind'] in ('p','u')}
    unique=[i for i in e['indexes'] if i['unique'] and i['name'] not in known]
    if unique:
        para('Additional unique indexes','Heading 3')
        for i in unique:
            p=para(i['definition'])
            for r in p.runs:r.font.size=Pt(9.5)

para('Storage and local application data','Heading 1')
para('Uploaded media is stored outside relational rows. Image-path columns refer to objects rather than image bytes. Display URLs can be signed and temporary. Authentication passwords are managed by Supabase Auth; provider API keys and SMTP credentials belong in service secrets.')
table(['Location','Stored content and reference'],[
['Supabase Storage','Profile avatars, appraisal photographs, pickup evidence and marketplace product images. Associated database columns retain object paths.'],
['SharedPreferences','Device appearance: ecocycle.appearance.v1 = system, light or dark. The appearance preference is device-local and introduces no ERD entity. Other local sign-in/session settings are implementation preferences, not business entities.'],
['App memory','Unsaved appraisal preview and transient form state. A preview does not become a saved quote until the customer continues to pickup details.'],
['Supabase Auth and Edge Function Secrets','Authentication state and service credentials. No card PAN, CVC, provider secret key or Gmail App Password belongs in a public business table.'],
],[2.05,5.15])
para('Source and maintenance notes','Heading 1')
para('Baseline: Chan Soon Kit_Project1.docx, section 4.2.2, Tables 4.1–4.20. All 20 extracted tables match the required field-name lists in supabase/data_dictionary_contract.md. Current definitions: read-only PostgreSQL schema introspection of project knhzluuoldxpvipzdmdr and the repository SQL composition. Cloud definitions take precedence for implemented tables; original report definitions take precedence for undeployed planned entities.')
para('The accompanying structured JSON includes every field, default, key, source-file hash and original-attribute coverage check. Internal source snapshots retain complete schema metadata. A later database migration requires regeneration of the dictionary. Changes kept only in a separate AI conversation or a different project directory cannot be inferred from the present repository.')
doc.core_properties.title='EcoCycle Complete Data Dictionary'
doc.core_properties.subject='FYP2 database schema and original Project 1 coverage'
doc.core_properties.author='EcoCycle Project'
for node in list(doc.element.xpath('.//w:pBdr'))+list(doc.styles.element.xpath('.//w:pBdr')):
    node.getparent().remove(node)
doc.save(OUT/'EcoCycle_Complete_Data_Dictionary.docx')

# Offline readable copy using the same structured rows, without personal data.
esc=lambda s:html.escape(str(s))
parts=['<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>EcoCycle Complete Data Dictionary</title><style>body{max-width:1350px;margin:32px auto;padding:0 22px;background:#f6f8fa;color:#172b32;font:15px/1.6 system-ui}h1,h2,h3{color:#101e24}header,article{background:white;padding:24px;margin:22px 0;border:1px solid #d9dfe4;border-radius:12px}table{width:100%;border-collapse:collapse;margin:18px 0;font-size:14px;table-layout:fixed}td,th{border:1px solid #d9d9d9;padding:10px;text-align:left;vertical-align:top;overflow-wrap:anywhere}th{background:#253c4b;color:white}tr:nth-child(even){background:#f3f6f8}small{color:#52636d}code{font-size:12px;white-space:pre-wrap;overflow-wrap:anywhere}input,select{font:inherit;padding:10px;border:1px solid #9cafba;border-radius:7px;max-width:100%}nav{position:sticky;top:0;background:#f6f8faee;padding:12px;z-index:2;display:flex;gap:14px;flex-wrap:wrap}.meta{color:#52636d}details{margin:12px 0}p{max-width:100ch}article[hidden]{display:none}@media(max-width:700px){body{padding:8px}article{padding:12px}table{font-size:12px}td,th{padding:6px}}</style><header><h1>EcoCycle Complete Data Dictionary</h1><p>2 November 2026 · Original Project 1 design plus verified FYP2 implementation.</p>']
parts.append(f'<p>{summary["cloud_application_tables"]} cloud application/support tables · {summary["cloud_application_columns"]} deployed application columns · 20 original entities and 133 original attributes covered · 7 planned entities · 2 local legacy definitions.</p>')
parts.append('<p>Cloud schema was read directly. All deployed application columns match the local SQL composition. Design-only and local-legacy definitions are explicitly labelled. No business records or credential values are included. The Word document contains the full explanatory report and User mapping.</p></header><nav><input id="search" type="search" placeholder="Search table or field" aria-label="Search table or field"><select id="status" aria-label="Filter deployment"><option>All statuses</option><option>Cloud verified</option><option>Original design only</option><option>Local legacy only</option></select><span id="count"></span></nav>')
for e in entities:
    parts.append(f'<article data-status="{esc(e["status"])}"><h2>{e["number"]} {esc(e["name"])}</h2><p class="meta">{esc(e["physical"])} · {esc(e["status"])}</p><p>{esc(e["purpose"])}</p><p>{esc(e["note"])}</p><table><colgroup><col style="width:20%"><col style="width:18%"><col style="width:27%"><col style="width:35%"></colgroup><tr><th>Field / origin</th><th>Type / null</th><th>Default / key</th><th>Description</th></tr>')
    for r in e['rows']:
        default='No default' if r['default'] is None else r['default']
        parts.append('<tr><td>'+esc(r['name'])+'<br><small>'+esc(r['origin'])+' · '+esc(r['physical'])+'</small></td><td>'+esc(r['type'])+'<br>'+('Nullable' if r['nullable'] else 'Required')+'</td><td><code>'+esc(default)+'</code><br>'+esc('; '.join(r['keys']))+'</td><td>'+esc(r['description'])+(('<br>Original format: '+esc(r['original_format'])+'; length: '+esc(r['original_length'])) if 'original_format' in r else '')+'</td></tr>')
    parts.append('</table><details><summary>Database constraints and unique indexes</summary>')
    for k in e['constraints']:parts.append('<p><code>'+esc(k['definition'])+'</code></p>')
    for i in e['indexes']:
        if i['unique']:parts.append('<p><code>'+esc(i['definition'])+'</code></p>')
    parts.append('</details></article>')
parts.append('<script>const q=document.querySelector("#search"),s=document.querySelector("#status"),a=[...document.querySelectorAll("article")];function filter(){let n=0;a.forEach(x=>{x.hidden=!(x.textContent.toLowerCase().includes(q.value.toLowerCase())&&(s.value==="All statuses"||x.dataset.status===s.value));if(!x.hidden)n++});document.querySelector("#count").textContent=n+" entities"}q.oninput=s.onchange=filter;filter();</script></html>')
PREVIEW.mkdir(parents=True,exist_ok=True)
(PREVIEW/'index.html').write_text(''.join(parts),encoding='utf-8')
print(json.dumps({k:v for k,v in summary.items() if k!='constraint_differences'},indent=2))
print('Constraint differences after version normalization',len(differences))
print('Document entities',len(entities),'rows',sum(len(e['rows']) for e in entities))
print('Render output directory',ROOT.parent/'EcoCycle_Local_Artifacts'/OUT.name/'qa/final-render')
print('Searchable preview',PREVIEW/'index.html')
