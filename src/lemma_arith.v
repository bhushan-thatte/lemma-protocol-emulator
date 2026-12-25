// 32-bit arithmetic with a short, fixed logic depth.
// The area-oriented mapper turns plain +, - and != 0 into chains 32 gates long. The speed-oriented one avoids that but
// makes the whole chip a third larger, and the longer wires cost more than the faster gates gain. So the rest of the
// chip is mapped for area, and the few wide operations are built here from small blocks it is not allowed to merge.
`default_nettype none
/* verilator lint_off DECLFILENAME */

// dec = v - 1, nz = (v != 0)
module lemma_dec (
    input  wire [31:0] v,
    output wire [31:0] dec,
    output wire        nz
);
  wire [7:0] any4;                                  // group g of four bits holds a 1
  wire [8:0] lower;                                 // some group below g does
  lemma_any4 groups (.v(v), .any4(any4));
  lemma_prefix8 prefix (.a(any4), .p(lower));
  assign nz = lower[8];
  genvar g;                                         // a bit flips when every bit below it is 0
  generate for (g = 0; g < 8; g = g + 1) begin : grp
    assign dec[4*g +: 4] = v[4*g +: 4] ~^ ({|v[4*g +: 3], |v[4*g +: 2], v[4*g], 1'b0} | {4{lower[g]}});
  end endgenerate
endmodule

// diff1 = a - b + 1, lt = (a < b), from one adder. a - b + 1 = a + ~b + 2: a row of half adders absorbs one of the
// two extra ones, the carry-in the other. The same sum without the carry-in is a - b, whose carry-out says a >= b.
module lemma_sub1 (
    input  wire [31:0] a, b,
    output wire [31:0] diff1,
    output wire        lt
);
  wire [31:0] s = a ~^ b, c = a & ~b;
  wire [31:0] t = {c[30:0], 1'b1};
  wire [3:0]  g0, g1;                               // carry out of each byte for carry in 0 and 1
  // carry into byte 1, 2, 3 (and out of byte 3): without and with the extra one
  wire k01 = g0[0], k02 = k01 ? g1[1] : g0[1], k03 = k02 ? g1[2] : g0[2], k04 = k03 ? g1[3] : g0[3];
  wire k11 = g1[0], k12 = k11 ? g1[1] : g0[1], k13 = k12 ? g1[2] : g0[2];
  wire [3:0] pick = {k13, k12, k11, 1'b1};
  assign lt = ~(c[31] | k04);
  genvar i;
  generate for (i = 0; i < 4; i = i + 1) begin : byt
    wire [7:0] s0, s1;
    lemma_add8 add (.a(s[8*i +: 8]), .b(t[8*i +: 8]), .s0(s0), .s1(s1), .c0(g0[i]), .c1(g1[i]));
    assign diff1[8*i +: 8] = pick[i] ? s1 : s0;
  end endgenerate
endmodule

(* keep_hierarchy *)
module lemma_any4 (input wire [31:0] v, output wire [7:0] any4);
  genvar g;
  generate for (g = 0; g < 8; g = g + 1) begin : grp
    assign any4[g] = |v[4*g +: 4];
  end endgenerate
endmodule

(* keep_hierarchy *)
module lemma_prefix8 (input wire [7:0] a, output wire [8:0] p);     // p[i] = OR of a[i-1:0]
  wire lo = |a[3:0];
  assign p = {lo | (|a[7:4]), lo | (|a[6:4]), lo | (|a[5:4]), lo | a[4], lo, |a[2:0], |a[1:0], a[0], 1'b0};
endmodule

(* keep_hierarchy *)
module lemma_add8 (input wire [7:0] a, b, output wire [7:0] s0, s1, output wire c0, c1);     // a + b and a + b + 1
  assign {c0, s0} = {1'b0, a} + {1'b0, b};
  assign {c1, s1} = {1'b0, a} + {1'b0, b} + 9'd1;
endmodule
