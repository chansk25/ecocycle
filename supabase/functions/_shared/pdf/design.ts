import { PDFDocument, PDFFont, PDFPage, rgb } from "npm:pdf-lib@1.17.1";
import fontkit from "npm:@pdf-lib/fontkit@1.1.1";
import { documentFonts } from "./font_manifest.ts";

const C = {
  green: rgb(8 / 255, 127 / 255, 91 / 255),
  ink: rgb(23 / 255, 59 / 255, 48 / 255),
  muted: rgb(88 / 255, 114 / 255, 105 / 255),
  line: rgb(216 / 255, 230 / 255, 223 / 255),
  mint: rgb(237 / 255, 247 / 255, 241 / 255),
  white: rgb(1, 1, 1),
};
const bytes = new Map<string, Promise<Uint8Array>>();
function fontBytes(name: string) {
  let pending = bytes.get(name);
  if (!pending) {
    pending = loadFont(name);
    bytes.set(name, pending);
    pending.catch(() => bytes.delete(name));
  }
  return pending;
}

async function loadFont(name: string): Promise<Uint8Array> {
  const source = documentFonts[name as keyof typeof documentFonts];
  if (!source) throw new Error("Unknown document font.");
  const project = Deno.env.get("SUPABASE_URL");
  let data: Uint8Array;
  if (project) {
    const response = await fetch(
      `${project}/storage/v1/object/public/ecocycle-document-assets/${source.path}`,
      { signal: AbortSignal.timeout(15000) },
    );
    if (!response.ok) {
      throw new Error(`Document font unavailable (${response.status}).`);
    }
    data = new Uint8Array(await response.arrayBuffer());
  } else {
    data = await Deno.readFile(
      new URL(`./fonts/EcoDocument-${name}.ttf`, import.meta.url),
    );
  }
  const hash = [
    ...new Uint8Array(
      await crypto.subtle.digest("SHA-256", new Uint8Array(data)),
    ),
  ].map((v) => v.toString(16).padStart(2, "0")).join("");
  if (hash !== source.sha256) {
    throw new Error("Document font integrity check failed.");
  }
  return data;
}

export function malaysiaTime(value: unknown) {
  const d = new Date(String(value));
  if (!Number.isFinite(d.getTime())) {
    throw new Error("Document date is invalid.");
  }
  const kl = new Date(d.getTime() + 8 * 3600_000);
  const months = [
    "Jan",
    "Feb",
    "Mar",
    "Apr",
    "May",
    "Jun",
    "Jul",
    "Aug",
    "Sep",
    "Oct",
    "Nov",
    "Dec",
  ];
  const pad = (v: number) => String(v).padStart(2, "0");
  return `${kl.getUTCDate()} ${
    months[kl.getUTCMonth()]
  } ${kl.getUTCFullYear()}, ${pad(kl.getUTCHours())}:${
    pad(kl.getUTCMinutes())
  } MYT`;
}

/** The same A4 grid, colours, spacing and fonts as Flutter's EcoPdf. */
export class EcoDocument {
  readonly width = 595.28;
  readonly height = 841.89;
  readonly left = 42;
  readonly contentWidth = this.width - 84;
  page!: PDFPage;
  y = 0;
  private constructor(
    readonly doc: PDFDocument,
    private regular: PDFFont,
    private bold: PDFFont,
    private fallback: PDFFont | undefined,
    private title: string,
    private reference: string,
  ) {
    this.newPage();
  }

  static async create(title: string, reference: string, content: string[]) {
    const doc = await PDFDocument.create();
    doc.registerFontkit(fontkit);
    const regular = await doc.embedFont(await fontBytes("Regular"), {
      subset: true,
    });
    const bold = await doc.embedFont(await fontBytes("Semibold"), {
      subset: true,
    });
    const fallback = content.some((t) => /[\u2E80-\uFFFF]/.test(t))
      ? await doc.embedFont(await fontBytes("CJK"), { subset: true })
      : undefined;
    doc.setTitle(`EcoCycle ${title} ${reference}`);
    doc.setAuthor("EcoCycle");
    return new EcoDocument(doc, regular, bold, fallback, title, reference);
  }
  private font(char: string, bold = false) {
    return char.codePointAt(0)! >= 0x2E80 && this.fallback
      ? this.fallback
      : bold
      ? this.bold
      : this.regular;
  }
  private measure(text: string, size: number, bold = false) {
    return [...text].reduce(
      (n, c) => n + this.font(c, bold).widthOfTextAtSize(c, size),
      0,
    );
  }
  private draw(
    text: string,
    x: number,
    y: number,
    size = 10,
    bold = false,
    color = C.ink,
  ) {
    let run = "", current: PDFFont | undefined;
    const flush = () => {
      if (!run || !current) return;
      this.page.drawText(run, { x, y, size, font: current, color });
      x += current.widthOfTextAtSize(run, size);
      run = "";
    };
    for (const char of text) {
      const f = this.font(char, bold);
      if (f !== current) {
        flush();
        current = f;
      }
      run += char;
    }
    flush();
  }
  private wrap(text: string, width: number, size = 10, bold = false): string[] {
    const result: string[] = [];
    for (const para of text.replace(/\r/g, "").split("\n")) {
      let line = "";
      for (const char of para) {
        if (line && this.measure(line + char, size, bold) > width) {
          const space = line.lastIndexOf(" ");
          if (space > line.length / 2) {
            result.push(line.slice(0, space));
            line = line.slice(space + 1) + char;
          } else {
            result.push(line);
            line = char;
          }
        } else line += char;
      }
      result.push(line.trimEnd());
    }
    return result;
  }
  private newPage() {
    this.page = this.doc.addPage([this.width, this.height]);
    this.page.drawRectangle({
      x: this.left,
      y: this.height - 36,
      width: this.contentWidth,
      height: 4,
      color: C.green,
    });
    this.draw("EcoCycle", this.left, this.height - 75, 25, true, C.green);
    this.draw("SMART E-WASTE", this.left, this.height - 90, 8, false, C.muted);
    const right = this.width - this.left;
    this.draw(
      "DOCUMENT REFERENCE",
      right - this.measure("DOCUMENT REFERENCE", 7.5),
      this.height - 58,
      7.5,
      false,
      C.muted,
    );
    const refs = this.wrap(this.reference, 225, 8.5);
    refs.forEach((s, i) =>
      this.draw(s, right - this.measure(s, 8.5), this.height - 74 - i * 12, 8.5)
    );
    const first = this.doc.getPageCount() === 1;
    this.draw(
      this.title,
      this.left,
      this.height - (first ? 132 : 118),
      first ? 23 : 14,
      true,
    );
    this.y = this.height - (first ? 153 : 139);
  }
  private ensure(height: number) {
    if (this.y - height < 66) this.newPage();
  }
  gap(size = 16) {
    this.y -= size;
  }
  hero(label: string, value: string, status: string) {
    this.ensure(97);
    this.page.drawRectangle({
      x: this.left,
      y: this.y - 77,
      width: this.contentWidth,
      height: 77,
      color: C.mint,
    });
    this.draw(
      label.toUpperCase(),
      this.left + 18,
      this.y - 23,
      8,
      false,
      C.muted,
    );
    this.draw(value, this.left + 18, this.y - 58, 29, true, C.green);
    const sw = this.measure(status, 8, true) + 22,
      sx = this.width - this.left - 18 - sw;
    this.page.drawRectangle({
      x: sx,
      y: this.y - 49,
      width: sw,
      height: 25,
      color: C.white,
    });
    this.draw(status, sx + 11, this.y - 40, 8, true, C.green);
    this.y -= 97;
  }
  section(title: string) {
    this.ensure(53);
    this.draw(title.toUpperCase(), this.left, this.y - 10, 9, true, C.green);
    this.y -= 24;
  }
  field(label: string, value: unknown) {
    if (value === null || value === undefined) return;
    const rows = this.wrap(String(value), this.contentWidth - 130, 10);
    const labels = this.wrap(label, 114, 9);
    const height = Math.max(rows.length * 15, labels.length * 14) + 12;
    this.ensure(height);
    labels.forEach((s, i) =>
      this.draw(s, this.left, this.y - 11 - i * 14, 9, false, C.muted)
    );
    rows.forEach((s, i) =>
      this.draw(s, this.left + 130, this.y - 11 - i * 15, 10)
    );
    this.y -= height;
  }
  paragraph(text: string) {
    for (const row of this.wrap(text, this.contentWidth, 9)) {
      this.ensure(15);
      this.draw(row, this.left, this.y - 10, 9, false, C.muted);
      this.y -= 15;
    }
  }
  note(title: string, text: string) {
    const rows = this.wrap(text, this.contentWidth - 28, 9),
      height = 44 + rows.length * 14;
    this.ensure(height + 18);
    this.y -= 12;
    this.page.drawRectangle({
      x: this.left,
      y: this.y - height,
      width: this.contentWidth,
      height,
      color: C.mint,
    });
    this.page.drawRectangle({
      x: this.left,
      y: this.y - height,
      width: 3,
      height,
      color: C.green,
    });
    this.draw(title, this.left + 14, this.y - 22, 9, true);
    rows.forEach((s, i) =>
      this.draw(s, this.left + 14, this.y - 39 - i * 14, 9, false, C.muted)
    );
    this.y -= height + 14;
  }
  async save() {
    const count = this.doc.getPageCount();
    this.doc.getPages().forEach((p, i) => {
      this.page = p;
      p.drawLine({
        start: { x: this.left, y: 48 },
        end: { x: this.width - this.left, y: 48 },
        thickness: .5,
        color: C.line,
      });
      this.draw(
        "EcoCycle  /  Keep this document for your records.",
        this.left,
        32,
        8,
        false,
        C.muted,
      );
      const page = `${i + 1} / ${count}`;
      this.draw(
        page,
        this.width - this.left - this.measure(page, 8),
        32,
        8,
        false,
        C.muted,
      );
    });
    return this.doc.save();
  }
}
