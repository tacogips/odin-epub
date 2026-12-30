package epub

import "core:strings"
import "core:unicode/utf8"

@(private)
xml_character :: proc(c: rune) -> bool {
	return c == 9 || c == 10 || c == 13 ||
	       (c >= 32 && c <= 0xd7ff) || (c >= 0xe000 && c <= 0xfffd) ||
	       (c >= 0x10000 && c <= 0x10ffff)
}

@(private)
entity_value :: proc(name: string) -> rune {
	if len(name) == 0 {return 0}
	if name[0] != '#' {return named_character(name)}
	part := name[1:]
	base: rune = 10
	if len(part) > 0 && (part[0] == 'x' || part[0] == 'X') {
		base = 16
		part = part[1:]
	}
	c: rune
	for i in 0 ..< len(part) {
		d, ok := hex_digit(part[i])
		if !ok || rune(d) >= base {return 0}
		c = c*base + rune(d)
		if c > 0x10ffff {return 0}
	}
	return c if xml_character(c) else 0
}

// Input is validated, private scratch. Decoding never expands a reference,
// and bytes emitted by an entity are never rescanned.
@(private)
xml_decode :: proc(data: []byte, lenient := false) -> string {
	dst := 0
	for i := 0; i < len(data); {
		if data[i] == '&' {
			c: rune
			width: int
			if lenient && i+1 < len(data) && data[i+1] == '#' {
				c, width = numeric_reference(data[i:])
			} else {
				end := strings.index_byte(string(data[i+1:min(len(data),i+34)]), ';')
				if end >= 0 {
					c = entity_value(string(data[i+1:i+1+end]))
					width = end+2
				}
			}
			if c != 0 {
				buf, n := utf8.encode_rune(c)
				dst += copy(data[dst:], buf[:n])
				i += width
				continue
			}
		}
		data[dst] = data[i]
		dst += 1
		i += 1
	}
	return string(data[:dst])
}

// HTML 4 named characters and XML apos. Generated from the standard
// html.entities.name2codepoint table, keeping lookup allocation-free.
@(private)
named_character :: proc(name: string) -> rune {
	switch name {
	case "AElig": return 198
	case "Aacute": return 193
	case "Acirc": return 194
	case "Agrave": return 192
	case "Alpha": return 913
	case "Aring": return 197
	case "Atilde": return 195
	case "Auml": return 196
	case "Beta": return 914
	case "Ccedil": return 199
	case "Chi": return 935
	case "Dagger": return 8225
	case "Delta": return 916
	case "ETH": return 208
	case "Eacute": return 201
	case "Ecirc": return 202
	case "Egrave": return 200
	case "Epsilon": return 917
	case "Eta": return 919
	case "Euml": return 203
	case "Gamma": return 915
	case "Iacute": return 205
	case "Icirc": return 206
	case "Igrave": return 204
	case "Iota": return 921
	case "Iuml": return 207
	case "Kappa": return 922
	case "Lambda": return 923
	case "Mu": return 924
	case "Ntilde": return 209
	case "Nu": return 925
	case "OElig": return 338
	case "Oacute": return 211
	case "Ocirc": return 212
	case "Ograve": return 210
	case "Omega": return 937
	case "Omicron": return 927
	case "Oslash": return 216
	case "Otilde": return 213
	case "Ouml": return 214
	case "Phi": return 934
	case "Pi": return 928
	case "Prime": return 8243
	case "Psi": return 936
	case "Rho": return 929
	case "Scaron": return 352
	case "Sigma": return 931
	case "THORN": return 222
	case "Tau": return 932
	case "Theta": return 920
	case "Uacute": return 218
	case "Ucirc": return 219
	case "Ugrave": return 217
	case "Upsilon": return 933
	case "Uuml": return 220
	case "Xi": return 926
	case "Yacute": return 221
	case "Yuml": return 376
	case "Zeta": return 918
	case "aacute": return 225
	case "acirc": return 226
	case "acute": return 180
	case "aelig": return 230
	case "agrave": return 224
	case "alefsym": return 8501
	case "alpha": return 945
	case "amp": return 38
	case "and": return 8743
	case "ang": return 8736
	case "apos": return 39
	case "aring": return 229
	case "asymp": return 8776
	case "atilde": return 227
	case "auml": return 228
	case "bdquo": return 8222
	case "beta": return 946
	case "brvbar": return 166
	case "bull": return 8226
	case "cap": return 8745
	case "ccedil": return 231
	case "cedil": return 184
	case "cent": return 162
	case "chi": return 967
	case "circ": return 710
	case "clubs": return 9827
	case "cong": return 8773
	case "copy": return 169
	case "crarr": return 8629
	case "cup": return 8746
	case "curren": return 164
	case "dArr": return 8659
	case "dagger": return 8224
	case "darr": return 8595
	case "deg": return 176
	case "delta": return 948
	case "diams": return 9830
	case "divide": return 247
	case "eacute": return 233
	case "ecirc": return 234
	case "egrave": return 232
	case "empty": return 8709
	case "emsp": return 8195
	case "ensp": return 8194
	case "epsilon": return 949
	case "equiv": return 8801
	case "eta": return 951
	case "eth": return 240
	case "euml": return 235
	case "euro": return 8364
	case "exist": return 8707
	case "fnof": return 402
	case "forall": return 8704
	case "frac12": return 189
	case "frac14": return 188
	case "frac34": return 190
	case "frasl": return 8260
	case "gamma": return 947
	case "ge": return 8805
	case "gt": return 62
	case "hArr": return 8660
	case "harr": return 8596
	case "hearts": return 9829
	case "hellip": return 8230
	case "iacute": return 237
	case "icirc": return 238
	case "iexcl": return 161
	case "igrave": return 236
	case "image": return 8465
	case "infin": return 8734
	case "int": return 8747
	case "iota": return 953
	case "iquest": return 191
	case "isin": return 8712
	case "iuml": return 239
	case "kappa": return 954
	case "lArr": return 8656
	case "lambda": return 955
	case "lang": return 9001
	case "laquo": return 171
	case "larr": return 8592
	case "lceil": return 8968
	case "ldquo": return 8220
	case "le": return 8804
	case "lfloor": return 8970
	case "lowast": return 8727
	case "loz": return 9674
	case "lrm": return 8206
	case "lsaquo": return 8249
	case "lsquo": return 8216
	case "lt": return 60
	case "macr": return 175
	case "mdash": return 8212
	case "micro": return 181
	case "middot": return 183
	case "minus": return 8722
	case "mu": return 956
	case "nabla": return 8711
	case "nbsp": return 160
	case "ndash": return 8211
	case "ne": return 8800
	case "ni": return 8715
	case "not": return 172
	case "notin": return 8713
	case "nsub": return 8836
	case "ntilde": return 241
	case "nu": return 957
	case "oacute": return 243
	case "ocirc": return 244
	case "oelig": return 339
	case "ograve": return 242
	case "oline": return 8254
	case "omega": return 969
	case "omicron": return 959
	case "oplus": return 8853
	case "or": return 8744
	case "ordf": return 170
	case "ordm": return 186
	case "oslash": return 248
	case "otilde": return 245
	case "otimes": return 8855
	case "ouml": return 246
	case "para": return 182
	case "part": return 8706
	case "permil": return 8240
	case "perp": return 8869
	case "phi": return 966
	case "pi": return 960
	case "piv": return 982
	case "plusmn": return 177
	case "pound": return 163
	case "prime": return 8242
	case "prod": return 8719
	case "prop": return 8733
	case "psi": return 968
	case "quot": return 34
	case "rArr": return 8658
	case "radic": return 8730
	case "rang": return 9002
	case "raquo": return 187
	case "rarr": return 8594
	case "rceil": return 8969
	case "rdquo": return 8221
	case "real": return 8476
	case "reg": return 174
	case "rfloor": return 8971
	case "rho": return 961
	case "rlm": return 8207
	case "rsaquo": return 8250
	case "rsquo": return 8217
	case "sbquo": return 8218
	case "scaron": return 353
	case "sdot": return 8901
	case "sect": return 167
	case "shy": return 173
	case "sigma": return 963
	case "sigmaf": return 962
	case "sim": return 8764
	case "spades": return 9824
	case "sub": return 8834
	case "sube": return 8838
	case "sum": return 8721
	case "sup": return 8835
	case "sup1": return 185
	case "sup2": return 178
	case "sup3": return 179
	case "supe": return 8839
	case "szlig": return 223
	case "tau": return 964
	case "there4": return 8756
	case "theta": return 952
	case "thetasym": return 977
	case "thinsp": return 8201
	case "thorn": return 254
	case "tilde": return 732
	case "times": return 215
	case "trade": return 8482
	case "uArr": return 8657
	case "uacute": return 250
	case "uarr": return 8593
	case "ucirc": return 251
	case "ugrave": return 249
	case "uml": return 168
	case "upsih": return 978
	case "upsilon": return 965
	case "uuml": return 252
	case "weierp": return 8472
	case "xi": return 958
	case "yacute": return 253
	case "yen": return 165
	case "yuml": return 255
	case "zeta": return 950
	case "zwj": return 8205
	case "zwnj": return 8204
	}
	return 0
}
