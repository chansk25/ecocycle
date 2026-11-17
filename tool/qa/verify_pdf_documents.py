"""Verify PDF text, page count, and embedded TrueType outlines; write preview outside repo."""
from pathlib import Path
import io
import json
import re
import sys
from pypdf import PdfReader
from fontTools.ttLib import TTFont
from PIL import Image, ImageDraw, ImageFont

base = Path(sys.argv[1]).resolve()
repo = Path(__file__).resolve().parents[2]
if base.is_relative_to(repo):
    raise ValueError('PDF previews must be outside the application repository.')

names = ['buyback-app','buyback-receipt','data-wipe-certificate','marketplace-receipt','marketplace-refunded','qa-long-buyback','qa-long-order']
results = []
for name in names:
    source = base / f'{name}.pdf'
    reader = PdfReader(source)
    text = '\n'.join(p.extract_text() for p in reader.pages)
    compact = re.sub(r'\s+', '', text)
    if name != 'qa-long-order':
        assert len(reader.pages) == 1, (name, 'Unexpected page break')
    else:
        assert len(reader.pages) > 1
        assert 'item32' in compact
        assert all('ITEM' in p.extract_text() for p in reader.pages[1:-1])
    if name != 'data-wipe-certificate':
        assert '陈小明' in text, (name, 'Chinese text was lost')
    if name.startswith('buyback'):
        assert 'RM450.00' in compact and '****9012' in compact
        assert '123456789012' not in compact
    if name.startswith('marketplace'):
        assert 'RM3,188.00' in compact and '-RM10.00' in compact
        assert '3monthswarranty' in compact and '1monthwarranty' in compact
    if name == 'marketplace-refunded':
        assert 're_QA_SAMPLE_NotARealRefund' in text
    if name == 'data-wipe-certificate':
        assert 'QA-DEMO-DEVICE-017' in text
        assert 'independentforensicverification' in compact
    assert 'MYT' in text
    checked = set()
    for page in reader.pages:
        for obj in page['/Resources']['/Font'].values():
            font = obj.get_object()
            descendant = font.get('/DescendantFonts', [font])[0].get_object()
            descriptor = descendant.get('/FontDescriptor')
            if not descriptor or '/FontFile2' not in descriptor:
                continue
            data = descriptor['/FontFile2'].get_data()
            if data in checked:
                continue
            checked.add(data)
            embedded = TTFont(io.BytesIO(data))
            # A subset may map Unicode correctly yet contain broken blank outlines.
            for glyph in embedded.getGlyphOrder():
                embedded['glyf'][glyph].getCoordinates(embedded['glyf'])
    results.append({'file':source.name, 'pages':len(reader.pages), 'bytes':source.stat().st_size, 'embedded_fonts_checked':len(checked), 'passed':True})
    (base / f'{name}.txt').write_text(text, encoding='utf-8')

(base / 'verification.json').write_text(json.dumps(results, indent=2), encoding='utf-8')
tiles = [('buyback-receipt','Buyback payout'),('data-wipe-certificate','Data wipe certificate'),('marketplace-receipt','Marketplace receipt'),('marketplace-refunded','Refunded order')]
sheet = Image.new('RGB',(1360,1100),'#EDF4F0')
draw = ImageDraw.Draw(sheet)
label_font = ImageFont.truetype('C:/Windows/Fonts/arial.ttf', 19)
for i,(name,label) in enumerate(tiles):
    im=Image.open(base/'render-final'/f'{name}-1.png').convert('RGB')
    im.thumbnail((620,470))
    x=(i%2)*680+(680-im.width)//2
    y=(i//2)*550+55
    draw.text(((i%2)*680+38,(i//2)*550+20), label, font=label_font, fill='#173B30')
    sheet.paste(im,(x,y))
sheet.save(base/'pdf-design-overview.png')
cards=''.join(f'<article><h2>{label}</h2><a href="{name}.pdf"><img src="render-final/{name}-1.png" alt="{label}"></a><p><a href="{name}.pdf">打开 PDF</a></p></article>' for name,label in tiles)
html='''<!doctype html><html lang="zh-CN"><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>EcoCycle PDF design</title><style>body{font:16px/1.6 system-ui;margin:0;background:#edf4f0;color:#173b30}main{max-width:1200px;margin:auto;padding:30px}h1{font-size:34px;margin-bottom:8px}.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(280px,1fr));gap:24px}article{background:white;padding:20px;border:1px solid #d8e6df;border-radius:16px}img{width:100%;border:1px solid #d8e6df}a{color:#087f5b}h2{font-size:20px}.note{background:#fff;padding:20px;border-radius:12px;margin:20px 0}</style><main><h1>EcoCycle · PDF 文件新设计</h1><p>2026-11-17 · 以下为 QA 示例，使用实际 App / 邮件 PDF 生成功能生成。</p><div class="note">统一绿色品牌页眉、金额与状态区、对齐的明细和页脚。支持中文姓名、长文字、商品表头重复和自动分页。回收收据与资料清除证书用于邮件附件；商城收据用于 App 下载。旧邮件附件不会自动改变。</div><section class="grid">'''+cards+'''</section><div class="note">验证：18 项 Flutter 测试、7 项 Deno 测试、Flutter analyze、云端字体读取，以及 7 份 PDF 的文字、分页和嵌入字体检查。所有预览保存在项目外。</div></main></html>'''
(base/'index.html').write_text(html,encoding='utf-8')
print(json.dumps(results,indent=2))
