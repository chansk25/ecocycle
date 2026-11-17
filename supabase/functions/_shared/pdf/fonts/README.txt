EcoCycle document fonts

Derived from Noto Sans and Noto Sans SC (Google Fonts), licensed under the
SIL Open Font License 1.1. The complete licenses are included in this folder.
Official sources:
https://github.com/google/fonts/tree/main/ofl/notosans
https://github.com/google/fonts/tree/main/ofl/notosanssc

EcoDocument-Regular / Semibold: static weight 400 / 600, Latin, Greek,
Cyrillic, Vietnamese and punctuation subset of Noto Sans.
EcoDocument-CJK: static weight 400, CJK punctuation, kana/bopomofo and Han
glyphs available in Noto Sans SC. This is the fallback for Chinese names.
These are renamed, modified subsets; no font CDN is contacted at runtime.

Rebuild with tool/qa/prepare_pdf_fonts.py after downloading the official
NotoSans[wdth,wght].ttf and NotoSansSC[wght].ttf into an external source folder,
renamed NotoSans.ttf / NotoSansSC.ttf respectively.

Flutter bundles this directory for offline PDF downloads. notification-email
loads and caches the same versioned font files from this project's public
ecocycle-document-assets bucket, verifying SHA-256 before use. This keeps the
Edge Function below the server-side deployment size limit. No third-party
font CDN is used. These are runtime resources and must remain in the repo.

New projects: run supabase/pdf_document_assets_20261117.sql, then run
tool/deploy_pdf_fonts.ps1 with -ProjectRef <your-project-ref> before deploying
notification-email. Upload new versioned fonts before changing the manifest.
Font bytes are embedded as small subsets in PDFs; readers need no network.
