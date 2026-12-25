"""Turn one induction over many assertions into one small obligation per assertion.

Obligation i: if every assertion held at the previous clock, and assertions 0..i-1 hold now, then i holds now.
All obligations together, plus the base case, give the same theorem as proving everything at once: by induction
over (clock, i). Nothing is ever assumed at the current clock that is not proved by an earlier obligation."""
import re
def match(s, i):
    d = 0
    for j in range(i, len(s)):
        d += (s[j] == "(") - (s[j] == ")")
        if d == 0: return j
    raise ValueError("unbalanced")
def rewrite(text, start=0):
    """assert (E); -> if (!(E)) ok_n = 0;   returns text and names"""
    out, names, n = "", [], start
    blocks = re.split(r"(?=always @\*)", re.sub(r"//.*", "", text))
    for b in blocks:
        ids, r, p = [], "", 0
        for m in re.finditer(r"(?:(\w+):\s*)?assert\s*\(", b):
            j = match(b, m.end() - 1); r += b[p:m.start()] + f"begin if (!{b[m.end()-1:j+1]}) ok_{n} = 1'b0; end"
            k = b.index(";", j); p = k + 1; line = b[m.end():j].strip(); names.append(m[1] or re.sub(r"\s+", " ", line)[:40]); ids.append(n); n += 1
        r += b[p:]
        if ids:
            decl = "".join(f"  reg ok_{i};\n" for i in ids); r = decl + r.replace("begin", "begin " + " ".join(f"ok_{i} = 1'b1;" for i in ids), 1)
        out += r
    return out, names
def driver(n):
    ok = ", ".join(f"ok_{i}" for i in range(n))
    return f"""
  wire [{n-1}:0] ok = {{{", ".join(f"ok_{i}" for i in reversed(range(n)))}}};
  reg okp = 1; always @(posedge clk) okp <= &ok;
  always @* assume (okp);
  generate for (genvar gi = 0; gi < {n}; gi = gi + 1) begin : ob
    if (gi < `OB) always @* assume (ok[gi]);
    else if (gi == `OB) always @* goal: assert (ok[gi]);
  end endgenerate
"""
