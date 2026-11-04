from pathlib import Path
import argparse,json,re
from collections import Counter
from docx import Document
import pdfplumber
from PIL import Image,ImageOps,ImageDraw

root=Path(__file__).resolve().parents[2]
out=root/'artifacts/data-dictionary-2026-11-02'
parser=argparse.ArgumentParser(description='Verify the dictionary using layout previews stored outside the project.')
parser.add_argument('--preview-dir',type=Path,default=root.parent/'EcoCycle_Local_Artifacts'/out.name/'qa',help='External QA folder containing final-render; contact sheets are saved here.')
preview_dir=parser.parse_args().preview_dir.resolve()
render_dir=preview_dir/'final-render'
if not render_dir.is_dir():
    parser.error(f'Rendered pages were not found at {render_dir}. Render the Word document to this directory first.')
data=json.loads((out/'EcoCycle_Complete_Data_Dictionary.json').read_text(encoding='utf-8'))
cloud=json.loads((out/'source/cloud_schema.json').read_text(encoding='utf-8'))
rows=[r for e in data['entities'] for r in e['rows']]
physical={r['physical']:r for r in rows}
missing=[];mismatched=[]
for t in cloud['tables']:
    for c in t['columns']:
        key=f"{t['schema']}.{t['name']}.{c['name']}"
        if key not in physical:missing.append(key);continue
        r=physical[key]
        if (r['type'],r['nullable'],r['default'])!=(c['type'],c['nullable'],c['default']):mismatched.append(key)
assert not missing and not mismatched,(missing,mismatched)
for coverage in data['original_coverage']:
    e=next(e for e in data['entities'] if e['name']==coverage['entity'])
    assert all(a['attribute'] in [r['name'] for r in e['rows']] for a in coverage['checks'])
doc=Document(out/'EcoCycle_Complete_Data_Dictionary.docx')
all_text='\n'.join(doc.element.xpath('.//w:t/text()'))
pronouns=Counter(re.findall(r'\b(?:I|we|us|our|ours|you|your|yours|he|him|his|she|her|hers|it|its|they|them|their|theirs)\b',all_text,re.I))
assert not pronouns,pronouns
pdf=render_dir/'EcoCycle_Complete_Data_Dictionary.pdf'
pdf_doc=pdfplumber.open(pdf)
f=pdf_doc.pages
layout=[]
for number,page in enumerate(f,1):
    words=page.extract_words()
    outside=[w for w in words if w['x0']<30 or w['x1']>page.width-30 or w['top']<10 or w['bottom']>page.height-10]
    body=[w for w in words if 40<w['top']<page.height-30]
    layout.append(dict(page=number,words=len(words),body_words=len(body),outside=outside))
assert not any(p['outside'] for p in layout),[p for p in layout if p['outside']]
assert all(p['body_words']>10 for p in layout),[p for p in layout if p['body_words']<=10]
for start in range(0,len(f),8):
    sheet=Image.new('RGB',(1560,2112),'#e8edf0')
    draw=ImageDraw.Draw(sheet)
    for slot,pi in enumerate(range(start,min(start+8,len(f)))):
        source=Image.open(render_dir/f'page-{pi+1}.png').convert('RGB')
        thumb=ImageOps.contain(source,(750,480))
        # Two columns and four rows; each complete page remains visible.
        x=(slot%2)*780+(780-thumb.width)//2;y=(slot//2)*528+30
        sheet.paste(thumb,(x,y));draw.text(((slot%2)*780+18,(slot//2)*528+8),f'PAGE {pi+1}',fill='black')
    sheet.save(preview_dir/f'contact-{start//8+1}.jpg',quality=92)
report=dict(cloud_fields_covered=sum(len(t['columns']) for t in cloud['tables']),original_attributes_covered=sum(x['original_attributes'] for x in data['original_coverage']),document_entities=len(data['entities']),document_field_rows=len(rows),pdf_pages=len(f),pronouns=dict(pronouns),missing_cloud_fields=missing,mismatched_cloud_fields=mismatched,layout=layout)
(out/'qa/document_validation.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
print(json.dumps({k:v for k,v in report.items() if k!='layout'},indent=2))
print('Short pages',[(p['page'],p['body_words']) for p in layout if p['body_words']<90])
print('Layout previews',preview_dir)
