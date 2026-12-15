import FlattenKit

// Boxes of real print for the layout tests, as fractions of the page from its
// top left: x, y, width, height. They come from Tesseract (`--psm 3 tsv`) run
// on flattened photographs of the printed test sheets, with the table rules
// painted out first so that it would read the cells. Its words are joined into
// one piece per line, cut where the gap between words is over one and a half
// line heights, which is roughly what the phone's reader gives. The text is
// as Tesseract read it, mistakes and all. Left out: stray marks on the page
// edge, specks, and a rule read as a letter at the start of a cell.
//
// The sheets are test pages only. Nothing in the layout code knows them.

enum LayoutFixtures {
    static func piece(_ text: String, _ x: Double, _ y: Double, _ width: Double, _ height: Double) -> TextLayout.Piece {
        TextLayout.Piece(text: text, x: x, y: y, width: width, height: height)
    }

    static let letterAspect = 2508.0 / 3245.0
    static let sheetDAspect = 2516.0 / 3256.0

    /// Sheet B, a letter, as photographed and flattened (2508 x 3245).
    static let letter: [TextLayout.Piece] = [
        piece("FlatScan evaluation target B (v2): an ordinary letter (no marks; scored by OCR and by comparison with the PDF)", 0.0825, 0.0444, 0.6667, 0.0126),
        piece("Print on US Letter at 100 % / Actual size, no Scaling, no fit lo page. Measure both bars with a ruler", 0.0829, 0.0586, 0.4083, 0.0083),
        piece("Northfield Garden Supply", 0.1392, 0.0986, 0.3018, 0.0197),
        piece("412 Orchard Lane, Millbrook, OR 97000 | (555) 014-2290", 0.1384, 0.1263, 0.3246, 0.0099),
        piece("December 14, 2026", 0.1392, 0.1658, 0.1368, 0.0102),
        piece("Account 30-447 1-902", 0.14, 0.1932, 0.1483, 0.0099),
        piece("Jordan Example", 0.1404, 0.2092, 0.1116, 0.0117),
        piece("88 Willow Court, Apt 3B", 0.1411, 0.2253, 0.1635, 0.012),
        piece("Riverton, OR 97001", 0.1419, 0.2413, 0.1344, 0.0102),
        piece("Re: Your seasonal order and delivery schedule", 0.1439, 0.2755, 0.3776, 0.0142),
        piece("Thank you for your order of December 2. We have reserved the items listed below and will deliver", 0.1451, 0.3029, 0.7285, 0.0129),
        piece("them in two parts, so that the plants arrive after the risk of a hard frost has passed. Please check", 0.1463, 0.3208, 0.7189, 0.0145),
        piece("the quantities and tell us of any change before January 15; after that date the nursery begins", 0.1463, 0.3381, 0.6882, 0.012),
        piece("potting and we can no longer swap varieties without a charge.", 0.1407, 0.351, 0.4641, 0.012),
        piece("Item", 0.1427, 0.3735, 0.0315, 0.0133),
        piece("Qty", 0.5642, 0.3757, 0.0223, 0.0133),
        piece("Unit", 0.6519, 0.3763, 0.0263, 0.0133),
        piece("Total", 0.7608, 0.3794, 0.0327, 0.0074),
        piece("Blueberry, Northland, 2 gal", 0.1443, 0.3951, 0.1667, 0.0108),
        piece("6", 0.5638, 0.3972, 0.0072, 0.008),
        piece("18.50", 0.6523, 0.3975, 0.0331, 0.008),
        piece("111.00", 0.7624, 0.3982, 0.0407, 0.008),
        piece("Raspberry canes, bundle of 10", 0.1439, 0.4151, 0.191, 0.0102),
        piece("2", 0.5638, 0.4173, 0.0068, 0.008),
        piece("24.00", 0.6511, 0.4176, 0.0343, 0.0083),
        piece("48.00", 0.7608, 0.4179, 0.0347, 0.0083),
        piece("Compost, screened, cubic yard", 0.1431, 0.4351, 0.1938, 0.0114),
        piece("3", 0.5638, 0.4373, 0.0068, 0.0083),
        piece("42.75", 0.6511, 0.4376, 0.0343, 0.0086),
        piece("128.25", 0.762, 0.4382, 0.0411, 0.0086),
        piece("Drip line kit, 50 ft", 0.1431, 0.4555, 0.1053, 0.0105),
        piece("1", 0.5646, 0.4579, 0.0044, 0.0083),
        piece("36.90", 0.6515, 0.4582, 0.0339, 0.0086),
        piece("36.90", 0.7612, 0.4589, 0.0339, 0.0086),
        piece("Delivery, two trips", 0.1427, 0.4761, 0.1116, 0.0114),
        piece("1", 0.5642, 0.4786, 0.0044, 0.0083),
        piece("30.00", 0.6511, 0.4789, 0.0339, 0.0089),
        piece("30.00", 0.7608, 0.4795, 0.0343, 0.0086),
        piece("Total", 0.1419, 0.4955, 0.0339, 0.0142),
        piece("354.15", 0.7608, 0.5005, 0.0419, 0.0086),
        piece("Before delivery, please clear a level place near the gate about two metres square. Our driver will leave the", 0.1356, 0.5316, 0.6563, 0.0133),
        piece("compost on a tarp if you are not at home, and the plants in the shade on the north side of the house. Water", 0.1356, 0.5467, 0.6615, 0.0142),
        piece("the blueberries within a day of delivery; the pots dry quickly in wind even in cool weather.", 0.1352, 0.5621, 0.549, 0.0129),
        piece("= Bring the pots indoors if a frost below -5 C is forecast in the first week.", 0.14, 0.5864, 0.4988, 0.0157),
        piece("* Mulch the raspberry canes with 5 cm of compost after planting.", 0.1407, 0.6052, 0.449, 0.0139),
        piece("= Keep this letter: it is your receipt for the deposit of 100.00.", 0.1415, 0.6231, 0.4147, 0.0126),
        piece("Kind regards,", 0.1415, 0.6616, 0.0925, 0.012),
        piece("Sam Placeholder, Orders", 0.1376, 0.7063, 0.1774, 0.0123),
        piece("Terms: deposits are refundable until January 15. Plants are guaranteed for one growing season when planted and watered as", 0.1364, 0.7424, 0.6025, 0.0096),
        piece("described above. Prices include tax where it applies. This letter was generated as a test page and refers to no real business.", 0.136, 0.7538, 0.5965, 0.0089),
        piece("Page 1 of 1", 0.8134, 0.9177, 0.053, 0.008),
    ]

    /// Sheet D's small ruled table and its label (page 2516 x 3256).
    static let fineTable: [TextLayout.Piece] = [
        piece("6b TABLE, 0.15 mm RULES, 7 pt", 0.091, 0.6534, 0.1324, 0.0077),
        piece("item", 0.0902, 0.6646, 0.0296, 0.0143),
        piece("Qty", 0.2097, 0.6689, 0.0195, 0.01),
        piece("Unit", 0.2713, 0.6689, 0.0205, 0.0098),
        piece("Amount", 0.3579, 0.6691, 0.0405, 0.0098),
        piece("Code", 0.4541, 0.67, 0.0258, 0.006),
        piece("Hume", 0.0864, 0.6807, 0.0358, 0.0135),
        piece("68.60", 0.2697, 0.6809, 0.026, 0.0146),
        piece("261", 0.2013, 0.6811, 0.0231, 0.0134),
        piece("3361.63", 0.3573, 0.6855, 0.0384, 0.0066),
        piece("XK-78854", 0.4531, 0.6855, 0.0473, 0.0066),
        piece("Kembie", 0.0904, 0.697, 0.0374, 0.0147),
        piece("286", 0.2061, 0.6973, 0.0181, 0.0147),
        piece("4392.65", 0.3563, 0.7022, 0.039, 0.0066),
        piece("RQ-16247", 0.4533, 0.7022, 0.0489, 0.0068),
        piece("12.61", 0.2697, 0.7024, 0.0244, 0.0066),
        piece("6080.75", 0.3553, 0.7147, 0.0393, 0.0146),
        piece("Farrow", 0.0922, 0.7154, 0.0342, 0.0147),
        piece("GQ-19969", 0.4529, 0.719, 0.0501, 0.0068),
        piece("39.19", 0.2685, 0.7193, 0.0262, 0.0068),
        piece("176", 0.2073, 0.7194, 0.0173, 0.0069),
        piece("9.38", 0.2677, 0.7317, 0.0209, 0.0147),
        piece("Galt", 0.0904, 0.7319, 0.0207, 0.0147),
        piece("29", 0.2047, 0.7319, 0.0127, 0.0147),
        piece("329.14", 0.3559, 0.736, 0.0324, 0.0068),
        piece("KL-97864", 0.4529, 0.736, 0.0461, 0.0066),
        piece("Farrow", 0.0902, 0.7482, 0.0342, 0.0147),
        piece("7345.30", 0.3555, 0.7483, 0.0388, 0.0147),
        piece("38.85", 0.2667, 0.7485, 0.027, 0.0147),
        piece("WN-95283", 0.4523, 0.7526, 0.0515, 0.0068),
        piece("457", 0.2047, 0.7529, 0.0183, 0.0068),
        piece("Hume", 0.0898, 0.7649, 0.0278, 0.0147),
        piece("382", 0.2039, 0.7654, 0.0185, 0.0147),
        piece("24.68", 0.2667, 0.7655, 0.0276, 0.0146),
        piece("BR-33240", 0.4523, 0.7695, 0.0485, 0.0069),
        piece("8114.43", 0.3549, 0.7697, 0.039, 0.0068),
        piece("Lome", 0.0884, 0.7818, 0.0286, 0.0147),
        piece("48", 0.2029, 0.7824, 0.0127, 0.0147),
        piece("7869.60", 0.3549, 0.7824, 0.0386, 0.0146),
        piece("48.04", 0.2661, 0.7826, 0.027, 0.0146),
        piece("TT-20631", 0.4519, 0.7865, 0.0457, 0.0069),
    ]

    /// Sheet D's mock receipt in faint fixed-width type, from an enlarged cut
    /// of the page. Its rows climb a little to the right.
    static let receipt: [TextLayout.Piece] = [
        piece("PINEBROOK MARKET #0417", 0.6701, 0.1015, 0.1528, 0.0087),
        piece("2290 Alder Street, Riverton OF", 0.6426, 0.1126, 0.2092, 0.009),
        piece("Tel (555) 013-7742", 0.684, 0.1243, 0.1252, 0.0086),
        piece("fime 17:42:08", 0.7825, 0.1459, 0.0917, 0.0078),
        piece("Date 11/09/2026", 0.6218, 0.1478, 0.1037, 0.008),
        piece("Reg 03", 0.8321, 0.1571, 0.0412, 0.0087),
        piece("Cashier 12 Dana", 0.6214, 0.1598, 0.1041, 0.0075),
        piece("3.49", 0.8471, 0.1792, 0.0264, 0.0078),
        piece("01 OAT MILK IL", 0.6222, 0.1823, 0.0974, 0.0076),
        piece("4.25", 0.8467, 0.191, 0.0268, 0.0071),
        piece("02 RYE LOAF", 0.6223, 0.1939, 0.0754, 0.0073),
        piece("5.10", 0.8464, 0.2022, 0.0268, 0.0073),
        piece("03 BUTTER UNSALTED 2506", 0.6222, 0.2037, 0.1598, 0.0088),
        piece("4.79", 0.8466, 0.2137, 0.0274, 0.007),
        piece("04 EGGS LARGE DOZ", 0.6223, 0.2158, 0.1171, 0.0079),
        piece("2.86", 0.8461, 0.225, 0.027, 0.007),
        piece("05 TOMATO VINE KG", 0.6224, 0.2274, 0.1175, 0.0077),
        piece("11.99", 0.8393, 0.2364, 0.0338, 0.0071),
        piece("06 COFFEE BEANS 340G", 0.6223, 0.2382, 0.1391, 0.0079),
        piece("3.15", 0.8461, 0.2476, 0.0265, 0.0071),
        piece("07 DISH SOAP", 0.6223, 0.2502, 0.0824, 0.0072),
        piece("$.40", 0.8454, 0.2588, 0.0266, 0.0073),
        piece("08 PAPER TOWEL 6PK", 0.6223, 0.2609, 0.128, 0.0077),
        piece("3.62", 0.8451, 0.2704, 0.0265, 0.0068),
        piece("09 APPLES GALA KG", 0.6223, 0.2722, 0.1172, 0.0074),
        piece("6.05", 0.845, 0.281, 0.0266, 0.0073),
        piece("10 BLACK TEA 40CT", 0.6228, 0.2831, 0.1163, 0.0074),
        piece("53.70", 0.8377, 0.3038, 0.0334, 0.0069),
        piece("SUBTOTAL", 0.6222, 0.3056, 0.0542, 0.0069),
        piece("TAX 7.25%", 0.6219, 0.3163, 0.0607, 0.0069),
        piece("VISA ****4471", 0.6214, 0.337, 0.0882, 0.0066),
    ]

    /// A crumpled copy of sheet B (2525 x 3267), of which Tesseract read little
    /// and much of it wrongly. Kept as it came: the boxes are tall and askew.
    static let crumpled: [TextLayout.Piece] = [
        piece("Re: Your seasonal order and delivery schedule", 0.1386, 0.2715, 0.3707, 0.0266),
        piece("Thank you for your order of December 2. We have rese ve", 0.1386, 0.296, 0.4305, 0.0251),
        piece("item", 0.1406, 0.3734, 0.0277, 0.0239),
        piece("Blueberry, Northland, 2 gal", 0.137, 0.3958, 0.1675, 0.0227),
        piece("SSpberry canes, bundle of.10", 0.135, 0.4215, 0.1933, 0.0208),
        piece(", =a aaa", 0.135, 0.4307, 0.1093, 0.0361),
        piece("cubic yarg", 0.2685, 0.4457, 0.0566, 0.0104),
        piece("livery ; please ear a level place near tho gate abe of tt", 0.1968, 0.5292, 0.322, 0.0288),
        piece("90S) cS a terp if you et at home, andt the plants int the", 0.1675, 0.55, 0.3493, 0.0202),
        piece("5 is forecast i in the first", 0.4376, 0.5865, 0.1505, 0.0205),
        piece("= wanes", 0.1402, 0.5886, 0.0578, 0.034),
        piece("e raspberry canes with 5 cm of compost after planting.", 0.2174, 0.5987, 0.3651, 0.0279),
        piece("2 Keep this letter: it is your receipt for the deposit of 100. 00.", 0.1402, 0.614, 0.4083, 0.0331),
        piece("i? we", 0.4059, 0.637, 0.0998, 0.0484),
        piece("t", 0.3347, 0.6468, 0.0119, 0.008),
        piece("Kind regards,", 0.1394, 0.6584, 0.0879, 0.0119),
        piece("naires", 0.5644, 0.6605, 0.0067, 0.0178),
        piece("“", 0.6119, 0.6633, 0.0032, 0.004),
        piece("owt Planted andwWatered as", 0.5545, 0.7306, 0.1818, 0.0324),
        piece("Page and refers to no real business.", 0.5552, 0.7625, 0.1743, 0.0119),
        piece(": Ree &", 0.0594, 0.8206, 0.042, 0.0119),
    ]
}
