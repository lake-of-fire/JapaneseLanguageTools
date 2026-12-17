import XCTest
import JapaneseText

final class JapaneseTextRubyTextProjectionTests: XCTestCase {
    func testComponentsPreserveExactSourceAndAgreeWithProjectionGrammar() {
        for text in [
            "", "そのまま", "前｜猫《ねこ》と｜犬《いぬ》後",
            "前｜壊れ｜猫《ねこ》後", "｜猫《ね｜こ》", "｜猫《》",
            "<ruby class='mnb-src'>猫<rt>ねこ</rt></ruby>後",
            "<ruby>猫</ruby>と｜犬《いぬ》", "か｜\u{3099}字《がじ》",
            "｜丽《れい》｜丸《まる》", "｜葛《かつ》\u{E0100}",
            "<ruby>振<rt>ふ</rt>り<rt/>仮名<rt>がな</rt></ruby>",
        ] {
            let components = rubyTextComponents(in: text)
            let projection = projectRubyText(text)
            XCTAssertEqual(Array(components.map(\.source).joined().utf8), Array(text.utf8), text)
            XCTAssertEqual(Array(components.map(\.surface).joined().utf8), Array(projection.surface.utf8), text)
            XCTAssertEqual(Array(components.map { $0.reading ?? $0.surface }.joined().utf8),
                           Array(projection.reading.utf8), text)
            XCTAssertEqual(components.contains { $0.reading != nil }, projection.containsRuby, text)
        }
    }

    func testPipeOnlyComponentsRetainHTMLAndExactScalarBoundaries() {
        let html = "<ruby>東京<rt>とうきょう</rt></ruby>"
        let text = html + "か｜\u{3099}字《がじ》｜葛《かつ》\u{FE00}"
        let components = rubyTextComponents(in: text, includingHTML: false)
        XCTAssertEqual(components.map(\.reading), [nil, "がじ", "かつ", nil])
        XCTAssertEqual(components.map { Array($0.surface.utf8) },
                       [html + "か", "\u{3099}字", "葛", "\u{FE00}"].map { Array($0.utf8) })
        XCTAssertEqual(Array(components.map(\.source).joined().utf8), Array(text.utf8))
        for malformed in ["｜東京", "｜東京《》", "｜東京《とう｜きょう》"] {
            let rejected = rubyTextComponents(in: malformed, includingHTML: false)
            XCTAssertEqual(rejected.map(\.source), [malformed])
            XCTAssertEqual(rejected.map(\.surface), [malformed])
            XCTAssertEqual(rejected.map(\.reading), [nil])
        }
    }

    func testProjectsAozoraRubyToCanonicalSurfaceAndReading() {
        let projection = projectRubyText("前｜猫《ねこ》後")

        XCTAssertEqual(projection.surface, "前猫後")
        XCTAssertEqual(projection.reading, "前ねこ後")
        XCTAssertTrue(projection.containsRuby)
        XCTAssertEqual("前｜猫《ねこ》後".removingRubyText, projection.surface)
        XCTAssertEqual("前｜猫《ねこ》後".replacingRubyText, projection.reading)
    }

    func testProjectsGeneratedHTMLRubyToCanonicalSurfaceAndReading() {
        let projection = projectRubyText("前<ruby>猫<rt>ねこ</rt></ruby>後")

        XCTAssertEqual(projection.surface, "前猫後")
        XCTAssertEqual(projection.reading, "前ねこ後")
        XCTAssertTrue(projection.containsRuby)
    }

    func testProjectsGeneratedRubyAttributesAndSurfaceWrapper() {
        let markup = """
        <ruby class='mnb-gen' data-comparison='1 > 0'><m-t>猫</m-t><rt aria-label="reading">ねこ</rt></ruby>
        """
        let projection = projectRubyText(markup)

        XCTAssertEqual(projection.surface, "猫")
        XCTAssertEqual(projection.reading, "ねこ")
        XCTAssertTrue(projection.containsRuby)
    }

    func testProjectsStandardRubyWithNestedTagsAndReadingParentheses() {
        let projection = projectRubyText(
            "前<ruby><rb><span>猫</span></rb><rp>(</rp><rt><em>ねこ</em></rt><rp>)</rp></ruby>後"
        )

        XCTAssertEqual(projection.surface, "前猫後")
        XCTAssertEqual(projection.reading, "前ねこ後")
        XCTAssertTrue(projection.containsRuby)
    }

    func testPreservesUnrelatedMarkupAndTextAroundRuby() {
        let projection = projectRubyText(
            "<b>前</b>｜猫《ねこ》と<ruby>犬<rt>いぬ</rt></ruby><i>後</i>"
        )

        XCTAssertEqual(projection.surface, "<b>前</b>猫と犬<i>後</i>")
        XCTAssertEqual(projection.reading, "<b>前</b>ねこといぬ<i>後</i>")
        XCTAssertTrue(projection.containsRuby)
    }

    func testMalformedRubyIsPreservedInsteadOfPartiallyProjected() {
        let inputs = [
            "前｜《ねこ》後",
            "前｜猫《》後",
            "前<ruby>猫</ruby>後",
            "前<ruby>猫<rt></rt></ruby>後",
        ]

        for input in inputs {
            let projection = projectRubyText(input)
            XCTAssertEqual(projection.surface, input)
            XCTAssertEqual(projection.reading, input)
            XCTAssertFalse(projection.containsRuby)
        }
    }

    func testMalformedAozoraPrefixDoesNotConsumeFollowingValidAnnotation() {
        let projection = projectRubyText("｜壊れた注釈 前｜猫《ねこ》後")

        XCTAssertEqual(projection.surface, "｜壊れた注釈 前猫後")
        XCTAssertEqual(projection.reading, "｜壊れた注釈 前ねこ後")
        XCTAssertTrue(projection.containsRuby)
    }

    func testBrokenPipeRubyCannotConsumeLiteralTextOrTheNextLine() {
        var literals = ["｜項目》猫《ねこ》"]
        for gap in ["\n", "\r", "\r\n", "\u{0B}", "\u{0C}", "\u{85}", "\u{2028}", "\u{2029}"] {
            literals += ["｜項目\(gap)猫《ねこ》", "｜猫《ね\(gap)こ》"]
        }
        for literal in literals {
            let input = literal + "｜犬《いぬ》"
            let projection = projectRubyText(input)
            XCTAssertEqual(projection.surface, literal + "犬")
            XCTAssertEqual(projection.reading, literal + "いぬ")
            XCTAssertFalse(projectRubyText(literal).containsRuby)
            let components = rubyTextComponents(in: input, includingHTML: false)
            XCTAssertEqual(components.map(\.source), [literal, "｜犬《いぬ》"])
            XCTAssertEqual(components.map(\.reading), [nil, "いぬ"])
        }
    }

    func testReadingContainersKeepOnlyThePrimaryRubyReading() {
        for markup in [
            "<ruby>漢<rt>かん</rt>字<rt>じ</rt><rtc>kanji</rtc></ruby>",
            "<ruby>漢字<rt>かんじ<rtc><rt>kan</rt><rt>ji</rt></rtc></ruby>",
            "<ruby>漢字<rtc>かんじ</rtc><rtc>kanji</rtc></ruby>",
            "<ruby>漢字<RTC class='reading'><em>かんじ</em></RTC></ruby>",
            "<ruby>漢字<rtc>\n<rt>かん</rt> <rt>じ</rt>\n</rtc><rtc><rt>kanji</rt></rtc></ruby>",
            "<ruby>漢字<rtc><rt>かん<rt>じ<rtc><rt>kanji</ruby>",
            "<ruby>漢字<rtc><rp>(</rp>かんじ<rp>)</rp></rtc></ruby>",
            "<ruby>漢字<rt>かんじ</rt><rtc/><rtc>kanji</rtc></ruby>",
            "<ruby><rb>漢</rb><rtc><rt>かん</rt></rtc><rb>字</rb><rtc><rt>じ</rt></rtc></ruby>",
            "<ruby>漢<rt>かん</rt>字<rtc>じ</rtc><rtc>ji</rtc></ruby>",
        ] {
            let projection = projectRubyText("前" + markup + "後")
            XCTAssertEqual(projection.surface, "前漢字後", markup)
            XCTAssertEqual(projection.reading, "前かんじ後", markup)
            let parts = rubyTextComponents(in: markup)
            XCTAssertEqual(parts.map(\.source), [markup])
            XCTAssertEqual(parts.map(\.surface), ["漢字"])
            XCTAssertEqual(parts.map(\.reading), ["かんじ"])
        }
    }

    func testEmptyOrUnmatchedReadingContainerPreservesTheOriginalMarkup() {
        for markup in ["<ruby>漢字<rtc></rtc></ruby>", "<ruby>漢字<rtc/></ruby>",
                       "<ruby>漢字<rt>かんじ</rt></rtc></ruby>"] {
            let projection = projectRubyText(markup)
            XCTAssertEqual(projection.surface, markup)
            XCTAssertEqual(projection.reading, markup)
            XCTAssertFalse(projection.containsRuby)
        }
    }

    func testHTMLRubyPreservesUnannotatedBaseAndHTML5OmittedClosingTags() {
        let trailingBase = projectRubyText("<ruby>漢<rt>かん</rt>字</ruby>")
        XCTAssertEqual(trailingBase.surface, "漢字")
        XCTAssertEqual(trailingBase.reading, "かん字")
        XCTAssertTrue(trailingBase.containsRuby)

        let omittedClosersWithRB = projectRubyText("<ruby><rb>漢<rp>(<rt>かん<rp>)<rb>字<rp>(<rt>じ<rp>)</ruby>")
        XCTAssertEqual(omittedClosersWithRB.surface, "漢字")
        XCTAssertEqual(omittedClosersWithRB.reading, "かんじ")
        XCTAssertTrue(omittedClosersWithRB.containsRuby)

        let omittedClosers = projectRubyText("<ruby>漢<rp>(<rt>かん<rp>)</rp>字<rp>(<rt>じ<rp>)</ruby>")
        XCTAssertEqual(omittedClosers.surface, "漢字")
        XCTAssertEqual(omittedClosers.reading, "かんじ")
        XCTAssertTrue(omittedClosers.containsRuby)

        let emptyThenAnnotated = projectRubyText("<ruby>漢<rt></rt>字<rt>じ</rt></ruby>")
        XCTAssertEqual(emptyThenAnnotated.surface, "漢字")
        XCTAssertEqual(emptyThenAnnotated.reading, "漢じ")
        XCTAssertTrue(emptyThenAnnotated.containsRuby)

        let emptyOnly = projectRubyText("<ruby>漢<rt></rt></ruby>")
        XCTAssertEqual(emptyOnly.surface, "<ruby>漢<rt></rt></ruby>")
        XCTAssertEqual(emptyOnly.reading, "<ruby>漢<rt></rt></ruby>")
        XCTAssertFalse(emptyOnly.containsRuby)

        let selfClosingEmptyReading = projectRubyText("<ruby>振<rt>ふ</rt>り<rt/>仮名<rt>がな</rt></ruby>")
        XCTAssertEqual(selfClosingEmptyReading.surface, "振り仮名")
        XCTAssertEqual(selfClosingEmptyReading.reading, "ふりがな")
        XCTAssertTrue(selfClosingEmptyReading.containsRuby)

        let selfClosingOnly = projectRubyText("<ruby>漢<rt/></ruby>")
        XCTAssertEqual(selfClosingOnly.surface, "<ruby>漢<rt/></ruby>")
        XCTAssertEqual(selfClosingOnly.reading, "<ruby>漢<rt/></ruby>")
        XCTAssertFalse(selfClosingOnly.containsRuby)

        let selfClosingRTClosesOpenReading = projectRubyText("<ruby>漢<rt>かん<rt/>字</ruby>")
        XCTAssertEqual(selfClosingRTClosesOpenReading.surface, "漢字")
        XCTAssertEqual(selfClosingRTClosesOpenReading.reading, "かん字")
        XCTAssertTrue(selfClosingRTClosesOpenReading.containsRuby)

        let selfClosingRTResetsOpenRP = projectRubyText("<ruby>漢<rp>(<rt/>字<rt>じ</rt></ruby>")
        XCTAssertEqual(selfClosingRTResetsOpenRP.surface, "漢字")
        XCTAssertEqual(selfClosingRTResetsOpenRP.reading, "漢じ")
        XCTAssertTrue(selfClosingRTResetsOpenRP.containsRuby)

        let selfClosingRBClosesOpenReading = projectRubyText("<ruby>漢<rt>かん<rb/>字</ruby>")
        XCTAssertEqual(selfClosingRBClosesOpenReading.surface, "漢字")
        XCTAssertEqual(selfClosingRBClosesOpenReading.reading, "かん字")
        XCTAssertTrue(selfClosingRBClosesOpenReading.containsRuby)

        let selfClosingRBResetsOpenRP = projectRubyText("<ruby>漢<rt>かん<rp>(<rb/>字</ruby>")
        XCTAssertEqual(selfClosingRBResetsOpenRP.surface, "漢字")
        XCTAssertEqual(selfClosingRBResetsOpenRP.reading, "かん字")
        XCTAssertTrue(selfClosingRBResetsOpenRP.containsRuby)

        let selfClosingRPClosesOpenReading = projectRubyText("<ruby>漢<rt>かん<rp/>字</ruby>")
        XCTAssertEqual(selfClosingRPClosesOpenReading.surface, "漢字")
        XCTAssertEqual(selfClosingRPClosesOpenReading.reading, "かん字")
        XCTAssertTrue(selfClosingRPClosesOpenReading.containsRuby)
    }

    func testHTMLRubyAttributeStateHandlesUnquotedApostrophesTrailingSlashesAndUnquotedLessThan() {
        // Apostrophe inside an unquoted attribute value must not open a quoted string.
        let unquotedApostrophe = projectRubyText("前<ruby data-note=don't>猫<rt>ねこ</rt></ruby>後")
        XCTAssertEqual(unquotedApostrophe.surface, "前猫後")
        XCTAssertEqual(unquotedApostrophe.reading, "前ねこ後")
        XCTAssertTrue(unquotedApostrophe.containsRuby)

        // Trailing slash inside an unquoted attribute value must not mark the tag self-closing.
        let unquotedTrailingSlash = projectRubyText("前<ruby data-url=https://a/>猫<rt>ねこ</rt></ruby>後")
        XCTAssertEqual(unquotedTrailingSlash.surface, "前猫後")
        XCTAssertEqual(unquotedTrailingSlash.reading, "前ねこ後")
        XCTAssertTrue(unquotedTrailingSlash.containsRuby)

        // Slash immediately after `=` starts an unquoted value, not self-closing.
        let slashValue = projectRubyText("<ruby data-path=/>猫<rt>ねこ</rt></ruby>")
        XCTAssertEqual(slashValue.surface, "猫")
        XCTAssertEqual(slashValue.reading, "ねこ")
        XCTAssertTrue(slashValue.containsRuby)

        // Quoted `<` and `>` remain valid inside quoted attribute values.
        let quotedAngleBrackets = projectRubyText(#"<ruby data-cmp="0 < 1" data-gt='2 > 1'>猫<rt>ねこ</rt></ruby>"#)
        XCTAssertEqual(quotedAngleBrackets.surface, "猫")
        XCTAssertEqual(quotedAngleBrackets.reading, "ねこ")
        XCTAssertTrue(quotedAngleBrackets.containsRuby)

        // Unquoted `<` inside any HTML tag must fail closed rather than swallowing markup.
        for malformed in [
            "<ruby data-x=1<2>猫<rt>ねこ</rt></ruby>",
            "<ruby <span >猫<rt>ねこ</rt></ruby>",
            "<ruby>猫<span data-x=1<2></span><rt>ねこ</rt></ruby>",
            "<ruby>猫<rt data-x=<bad>ねこ</rt></ruby>",
        ] {
            let projection = projectRubyText(malformed)
            XCTAssertEqual(projection.surface, malformed, malformed)
            XCTAssertEqual(projection.reading, malformed, malformed)
            XCTAssertFalse(projection.containsRuby, malformed)
        }
    }

    func testHTMLRubyAllowsNamespacedTagsAndRequiresASCIIAlphaTagStart() {
        let namespaced = projectRubyText(
            "前<ruby><epub:span class=\"emph\">猫</epub:span><rt><xhtml:em>ねこ</xhtml:em></rt></ruby>後"
        )
        XCTAssertEqual(namespaced.surface, "前猫後")
        XCTAssertEqual(namespaced.reading, "前ねこ後")
        XCTAssertTrue(namespaced.containsRuby)

        // Leading colon, digit, or hyphen is not a valid HTML/XHTML tag name start.
        for invalidTag in [
            "<ruby><:span>猫</:span><rt>ねこ</rt></ruby>",
            "<ruby><1span>猫</1span><rt>ねこ</rt></ruby>",
            "<ruby><-span>猫</-span><rt>ねこ</rt></ruby>",
        ] {
            let projection = projectRubyText(invalidTag)
            XCTAssertEqual(projection.surface, invalidTag, invalidTag)
            XCTAssertEqual(projection.reading, invalidTag, invalidTag)
            XCTAssertFalse(projection.containsRuby, invalidTag)
        }
    }

    func testHTMLRubySkipsHTMLCommentsInsideRubyAndFailsClosedOnUnclosedComments() {
        let commented = projectRubyText(
            "前<ruby><!-- leading -->猫<!-- </ruby><rt>fake</rt> --><rt><!-- rt -->ねこ</rt><!-- trailing --></ruby>後"
        )
        XCTAssertEqual(commented.surface, "前猫後")
        XCTAssertEqual(commented.reading, "前ねこ後")
        XCTAssertTrue(commented.containsRuby)

        let emptyComment = projectRubyText("<ruby><!---->猫<rt>ねこ</rt></ruby>")
        XCTAssertEqual(emptyComment.surface, "猫")
        XCTAssertEqual(emptyComment.reading, "ねこ")
        XCTAssertTrue(emptyComment.containsRuby)

        let unclosedComment = "<ruby><!-- unclosed 猫<rt>ねこ</rt></ruby>"
        let rejected = projectRubyText(unclosedComment)
        XCTAssertEqual(rejected.surface, unclosedComment)
        XCTAssertEqual(rejected.reading, unclosedComment)
        XCTAssertFalse(rejected.containsRuby)
    }

    func testNestedHTMLRubyIsPreservedVerbatimWithoutMangling() {
        let nestedCases = [
            "前<ruby>漢<ruby>字<rt>じ</rt></ruby><rt>かんじ</rt></ruby>後",
            "前<ruby><ruby>東<rt>とう</rt>南<rt>なん</rt></ruby><rt>たつみ</rt></ruby>後",
            "前<ruby>外<ruby>内<rt>うち</rt></ruby></ruby>後",
            "<ruby><ruby><ruby>猫<rt>ねこ</rt></ruby><rt>ネコ</rt></ruby><rt>cat</rt></ruby>",
            "<ruby>漢<rt><ruby>か<rt>K</rt></ruby></rt></ruby>",
        ]
        for input in nestedCases {
            let projection = projectRubyText(input)
            XCTAssertEqual(projection.surface, input, input)
            XCTAssertEqual(projection.reading, input, input)
            XCTAssertFalse(projection.containsRuby, input)
            let components = rubyTextComponents(in: input)
            XCTAssertEqual(components.map(\.source), [input], input)
            XCTAssertEqual(components.map(\.surface), [input], input)
            XCTAssertEqual(components.map(\.reading), [nil], input)
        }

        // A valid ruby following a balanced nested ruby is still projected cleanly.
        let nestedThenValid = "前<ruby>漢<ruby>字<rt>じ</rt></ruby><rt>かんじ</rt></ruby>と<ruby>犬<rt>いぬ</rt></ruby>後"
        let projection = projectRubyText(nestedThenValid)
        XCTAssertEqual(projection.surface, "前<ruby>漢<ruby>字<rt>じ</rt></ruby><rt>かんじ</rt></ruby>と犬後")
        XCTAssertEqual(projection.reading, "前<ruby>漢<ruby>字<rt>じ</rt></ruby><rt>かんじ</rt></ruby>といぬ後")
        XCTAssertTrue(projection.containsRuby)
        let components = rubyTextComponents(in: nestedThenValid)
        XCTAssertEqual(components.map(\.source).joined(), nestedThenValid)
        XCTAssertEqual(components.map(\.surface).joined(), projection.surface)
        XCTAssertEqual(components.map { $0.reading ?? $0.surface }.joined(), projection.reading)

        // An unclosed outer <ruby> prefix does not swallow a later valid <ruby>.
        let unclosedPrefix = "前<ruby>壊れ <ruby>犬<rt>いぬ</rt></ruby>後"
        let unclosedProjection = projectRubyText(unclosedPrefix)
        XCTAssertEqual(unclosedProjection.surface, "前<ruby>壊れ 犬後")
        XCTAssertEqual(unclosedProjection.reading, "前<ruby>壊れ いぬ後")
        XCTAssertTrue(unclosedProjection.containsRuby)

        // An unclosed comment inside a nested <ruby> fails closed rather than treating
        // </ruby> tokens inside the comment as real closers.
        let nestedUnclosedComment = "<ruby>漢<ruby><!-- unclosed </ruby></ruby><ruby>犬<rt>いぬ</rt></ruby>"
        let nestedCommentProjection = projectRubyText(nestedUnclosedComment)
        XCTAssertEqual(nestedCommentProjection.surface, "<ruby>漢<ruby><!-- unclosed </ruby></ruby>犬")
        XCTAssertEqual(nestedCommentProjection.reading, "<ruby>漢<ruby><!-- unclosed </ruby></ruby>いぬ")
        XCTAssertTrue(nestedCommentProjection.containsRuby)
    }
}
