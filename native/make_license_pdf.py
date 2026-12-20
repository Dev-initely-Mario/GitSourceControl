"""Generate the complete offline EULA PDF from the included page images.

The publisher supplied all 13 pages of Epic's December 10, 2026 agreement.
These are rendered copies, with adjusted contrast; no text was transcribed.
"""
from pathlib import Path
import fitz

root = Path(__file__).resolve().parents[1]
license_dir = root / 'payload' / 'Licenses'
pages = sorted((license_dir / 'UE-5.9.0').glob('page-*.jpg'))
assert [p.name for p in pages] == [f'page-{i:02}.jpg' for i in range(1, 14)]
output = license_dir / 'UE-5.9.0.pdf'
with fitz.open() as pdf:
    for source in pages:
        page = pdf.new_page(width=612, height=792)
        page.insert_image(page.rect, filename=str(source))
    pdf.set_metadata({'title': 'Unreal Engine End User License Agreement - December 10, 2026',
                      'subject': 'Complete publisher-supplied pages; contrast adjusted for readability. No transcription.'})
    pdf.save(output, garbage=4, deflate=True)
with fitz.open(output) as check:
    assert len(check) == 13
print(f'Generated {output.name}: 13 pages, {output.stat().st_size} bytes')
