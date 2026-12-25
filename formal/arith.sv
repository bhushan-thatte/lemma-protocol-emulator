// The hand-built arithmetic equals the plain expressions for every operand.  usage: python3 formal/arith.py
module arith (input [31:0] a, b);
  wire [31:0] dec, diff1; wire nz, lt;
  lemma_dec  u (.v(a), .dec(dec), .nz(nz));
  lemma_sub1 w (.a(a), .b(b), .diff1(diff1), .lt(lt));
  always @* begin
    assert (dec == a - 32'd1);  assert (nz == (a != 0));
    assert (diff1 == a - b + 32'd1);  assert (lt == (a < b));
  end
endmodule
