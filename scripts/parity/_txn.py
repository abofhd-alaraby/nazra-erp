"""الـrollback بيتكتب كمعاملة واحدة صريحة.

الفشل جوه الملف لازم يرجّع كل حاجة، مش يسيب شغل نصّه. الملفات المولّدة بتلفّ
الجسم بـ`begin;` … `commit;` من هنا، مش بالإيد، عشان إعادة التوليد ماتمسحهاش.
"""
import re


def ensure_txn(text: str) -> str:
    if re.search(r"^begin;$", text, re.M):
        return text
    lines = text.splitlines()
    idx = next((i for i, l in enumerate(lines) if l.strip() and not l.strip().startswith("--")), len(lines))
    lines.insert(idx, "begin;")
    while lines and not lines[-1].strip():
        lines.pop()
    lines.append("commit;")
    return "\n".join(lines) + "\n"
