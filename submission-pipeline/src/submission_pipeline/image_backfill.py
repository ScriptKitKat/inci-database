import base64
import html
import logging
from dataclasses import dataclass, field
from io import BytesIO
from pathlib import Path
from typing import Any

from PIL import Image, UnidentifiedImageError

from . import db
from .obf import ImageMatch, OpenBeautyFacts, OpenBeautyFactsError

logger = logging.getLogger(__name__)

BUCKET = "product-images"
MAX_IMAGE_BYTES = 5 * 1024 * 1024
MAX_DOWNLOAD_BYTES = 25 * 1024 * 1024
PAGE_SIZE = 1000


@dataclass
class Outcome:
    product: dict[str, Any]
    status: str
    match: ImageMatch | None = None
    image: bytes | None = None
    detail: str = ""


@dataclass
class Report:
    outcomes: list[Outcome] = field(default_factory=list)

    def counters(self) -> dict[str, int]:
        counts = {"checked": len(self.outcomes), "matched": 0, "uploaded": 0, "unmatched": 0, "skipped": 0, "failed": 0}
        for outcome in self.outcomes:
            if outcome.status in ("matched", "uploaded"):
                counts["matched"] += 1
            if outcome.status in counts and outcome.status != "matched":
                counts[outcome.status] += 1
        return counts


def to_jpeg(data: bytes) -> bytes:
    try:
        image = Image.open(BytesIO(data))
        image.load()
    except (UnidentifiedImageError, OSError, Image.DecompressionBombError) as error:
        raise ValueError("downloaded file is not a readable image") from error
    if image.mode in ("RGBA", "LA", "P"):
        image = image.convert("RGBA")
        background = Image.new("RGB", image.size, "white")
        background.paste(image, mask=image.getchannel("A"))
        image = background
    else:
        image = image.convert("RGB")
    while True:
        for quality in (90, 82, 74, 65):
            output = BytesIO()
            image.save(output, format="JPEG", quality=quality, optimize=True)
            if output.tell() <= MAX_IMAGE_BYTES:
                return output.getvalue()
        if max(image.size) <= 400:
            raise ValueError("image cannot be reduced below 5 MB")
        image = image.resize((max(1, image.width // 2), max(1, image.height // 2)))


def select_products(
    products: list[dict[str, Any]],
    limit: int | None,
    only_ids: set[str] | None,
    skip_ids: set[str],
) -> list[dict[str, Any]]:
    chosen = [
        product
        for product in products
        if product["id"] not in skip_ids and (only_ids is None or product["id"] in only_ids)
    ]
    return chosen[:limit] if limit is not None else chosen


def brand_name(product: dict[str, Any]) -> str:
    brand = product.get("brands")
    if isinstance(brand, list):
        brand = brand[0] if brand else None
    return str(brand.get("name") or "") if isinstance(brand, dict) else ""


def process_product(product: dict[str, Any], obf: OpenBeautyFacts, dry_run: bool, preview: bool) -> Outcome:
    product_id = product["id"]
    try:
        match = obf.find_image(brand_name(product), product["name"], product.get("barcode"))
    except OpenBeautyFactsError as error:
        return Outcome(product, "failed", detail=f"lookup failed: {error}")
    if match is None:
        return Outcome(product, "unmatched")
    if dry_run:
        if not preview:
            return Outcome(product, "matched", match)
        try:
            image = to_jpeg(obf.download_image(match.image_url, MAX_DOWNLOAD_BYTES))
        except (OpenBeautyFactsError, ValueError) as error:
            return Outcome(product, "matched", match, detail=f"preview image unavailable: {error}")
        return Outcome(product, "matched", match, image)
    try:
        if db.has_front_image(product_id):
            return Outcome(product, "skipped", match, detail="front image already exists")
        image = to_jpeg(obf.download_image(match.image_url, MAX_DOWNLOAD_BYTES))
        db.upload_front_image(product_id, image)
        if not db.insert_front_image(product_id):
            return Outcome(product, "skipped", match, detail="front image already exists")
    except Exception as error:
        return Outcome(product, "failed", match, detail=str(error))
    return Outcome(product, "uploaded", match, image)


def run(
    obf: OpenBeautyFacts,
    dry_run: bool,
    preview_html: Path | None,
    limit: int | None,
    only_ids: set[str] | None,
    skip_ids: set[str],
) -> dict[str, int]:
    products = select_products(db.products_missing_front_image(), limit, only_ids, skip_ids)
    report = Report()
    for product in products:
        outcome = process_product(product, obf, dry_run, preview_html is not None)
        if outcome.status == "failed" or outcome.detail:
            logger.warning("%s %s: %s", product["id"], outcome.status, outcome.detail)
        report.outcomes.append(outcome)
    if preview_html is not None:
        preview_html.write_text(render_preview(report, dry_run), encoding="utf-8")
    return report.counters()


def image_cell(outcome: Outcome) -> str:
    if outcome.image:
        encoded = base64.b64encode(outcome.image).decode("ascii")
        return f'<img src="data:image/jpeg;base64,{encoded}" alt="">'
    if outcome.match:
        return f'<a href="{html.escape(outcome.match.image_url)}">{html.escape(outcome.match.image_url)}</a>'
    return ""


def render_preview(report: Report, dry_run: bool) -> str:
    matched = [outcome for outcome in report.outcomes if outcome.match is not None]
    unmatched = [outcome for outcome in report.outcomes if outcome.match is None]
    rows = []
    for outcome in matched:
        product = outcome.product
        match = outcome.match
        rows.append(
            "<tr>"
            f"<td><input type=\"checkbox\" value=\"{html.escape(product['id'])}\"></td>"
            f"<td>{image_cell(outcome)}</td>"
            f"<td>{html.escape(brand_name(product))}<br>{html.escape(product['name'])}<br>"
            f"<small>{html.escape(product.get('barcode') or '')}</small></td>"
            f"<td>{html.escape(match.brands)}<br>{html.escape(match.product_name)}<br>"
            f"<small>{html.escape(match.code)}</small></td>"
            f"<td>{match.score:.3f}<br><small>{html.escape(match.source)}</small></td>"
            f"<td>{html.escape(outcome.status)}<br><small>{html.escape(outcome.detail)}</small></td>"
            f"<td><code>{html.escape(product['id'])}</code></td>"
            "</tr>"
        )
    missing = "".join(
        "<tr>"
        f"<td>{html.escape(brand_name(outcome.product))}</td>"
        f"<td>{html.escape(outcome.product['name'])}</td>"
        f"<td>{html.escape(outcome.product.get('barcode') or '')}</td>"
        f"<td>{html.escape(outcome.status)}</td>"
        f"<td>{html.escape(outcome.detail)}</td>"
        f"<td><code>{html.escape(outcome.product['id'])}</code></td>"
        "</tr>"
        for outcome in unmatched
    )
    counts = report.counters()
    summary = ", ".join(f"{key}: {value}" for key, value in counts.items())
    mode = "Dry run: nothing was uploaded or inserted." if dry_run else "Live run."
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Open Beauty Facts image backfill preview</title>
<style>
body {{ font-family: -apple-system, sans-serif; margin: 24px; color: #222; }}
table {{ border-collapse: collapse; width: 100%; margin-bottom: 32px; }}
th, td {{ border: 1px solid #ddd; padding: 8px; vertical-align: top; text-align: left; }}
th {{ background: #f6f6f6; }}
img {{ max-width: 160px; max-height: 160px; }}
small {{ color: #666; }}
</style>
</head>
<body>
<h1>Open Beauty Facts image backfill preview</h1>
<p>{mode} {html.escape(summary)}</p>
<h2>Matched products ({len(matched)})</h2>
<table>
<thead><tr><th>Skip</th><th>Proposed image</th><th>Glowly product</th><th>Open Beauty Facts</th><th>Score</th><th>Status</th><th>Product ID</th></tr></thead>
<tbody>
{"".join(rows)}
</tbody>
</table>
<p>Checked skip boxes are only a visual aid. Pass their product IDs with <code>--skip-ids</code> on the live run.</p>
<h2>Unmatched products ({len(unmatched)})</h2>
<table>
<thead><tr><th>Brand</th><th>Product</th><th>Barcode</th><th>Status</th><th>Detail</th><th>Product ID</th></tr></thead>
<tbody>
{missing}
</tbody>
</table>
</body>
</html>
"""
