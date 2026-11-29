"Criterion 12 (golden part): allocation loops do not grow memory.
 The full 1,000,000-iteration measurement is a runner check in stalk-test."
| before after |

1 to: 50000 do: [:i | NSObject new. NSString stringWithFormat: '%d' with: i. {i}].
before := sys physFootprint.
1 to: 200000 do: [:i | NSObject new. NSMutableArray new. NSString stringWithFormat: '%d' with: i. {i. i}. i printString].
after := sys physFootprint.
after - before < 4000000. "=> true"
before := sys physFootprint.
1 to: 200000 do: [:i | [:x | x] value: i. 3 @ 4. #(1 2) collect: [:y | y]].
after := sys physFootprint.
after - before < 4000000. "=> true"
