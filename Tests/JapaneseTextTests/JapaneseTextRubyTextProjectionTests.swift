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
}
