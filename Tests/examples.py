"""Optional integration test using independently generated Office documents."""
import json
from pathlib import Path
import subprocess

import docx
import openpyxl
import pptx

out = Path(".build/examples")
out.mkdir(parents=True, exist_ok=True)

word = docx.Document()
word.styles["Normal"].font.name = "Lato"
word.styles["Heading 1"].font.name = "Unused"
word.add_paragraph("Body")
word.add_paragraph().add_run("Example").font.name = "Arial"
word.sections[0].header.paragraphs[0].add_run("Header").font.name = "Roboto"
word.save(out / "Word.docx")

deck = pptx.Presentation()
slide = deck.slides.add_slide(deck.slide_layouts[0])
slide.shapes.title.text = "Title"
run = slide.placeholders[1].text_frame.paragraphs[0].add_run()
run.text = "Subtitle"
run.font.name = "ABeeZee"
deck.save(out / "PowerPoint.pptx")

book = openpyxl.Workbook()
book.active["A1"] = "中文测试"
book.active["A1"].font = openpyxl.styles.Font(name="Ma Shan Zheng")
book.active["A2"] = 123
book.active["A2"].font = openpyxl.styles.Font(name="Lato")
book.active["B3"].font = openpyxl.styles.Font(name="Unused")
book.save(out / "Excel.xlsx")

for name, expected in [
    ("Word.docx", {"Lato", "Arial", "Roboto"}),
    ("PowerPoint.pptx", {"Calibri", "ABeeZee"}),
    ("Excel.xlsx", {"Ma Shan Zheng", "Lato"}),
]:
    result = json.loads(subprocess.check_output(["dist/fontfetch", "--json", out / name]))
    actual = {row["name"] for row in result["findings"]}
    print(name, sorted(actual), result["warnings"])
    assert actual == expected and not result["warnings"], result
