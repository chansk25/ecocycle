from pathlib import Path
from docx import Document
from lxml import etree
import json

source=Path(r'C:\Users\chansk\OneDrive\Desktop\RSDY3S1\fyp\Chan Soon Kit_Project1\Chan Soon Kit_Project1.docx')
root=Path(__file__).resolve().parents[2]
source_data=root/'artifacts/data-dictionary-2026-11-02/source'
out=root.parent/'EcoCycle_Local_Artifacts/data-dictionary-2026-11-02/source/report_images'
out.mkdir(parents=True,exist_ok=True)
source_data.mkdir(parents=True,exist_ok=True)
d=Document(source)
events=[]
for i,p in enumerate(d.paragraphs):
    if not 1002<=i<=1064: continue
    images=[]
    for e in p._p.iter():
        for key,value in e.attrib.items():
            if key.startswith('{http://schemas.openxmlformats.org/officeDocument/2006/relationships}'):
                part=d.part.related_parts.get(value)
                if part is not None and 'image' in part.content_type:
                    suffix=part.partname.split('.')[-1]
                    dest=out/f'{i}-{len(images)}.{suffix}'
                    dest.write_bytes(part.blob)
                    images.append(str(dest))
    if p.text or images: events.append(dict(paragraph=i,text=p.text,images=images))
(source_data/'report_dictionary_images.json').write_text(json.dumps(events,indent=2),encoding='utf-8')
print(json.dumps(events,indent=2))
print('XML tables',len(d.element.xpath('.//w:tbl')))
tables=[]
for ti,t in enumerate(d.element.xpath('.//w:tbl')):
    rows=[]
    for tr in t.xpath('./w:tr'):
        rows.append([' '.join(tc.xpath('.//w:t/text()')) for tc in tr.xpath('./w:tc')])
    tables.append(rows)
    print(ti,repr(rows[:2])[:430])
(source_data/'report_all_tables.json').write_text(json.dumps(tables,ensure_ascii=False,indent=2),encoding='utf-8')
