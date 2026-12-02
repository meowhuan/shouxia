import XCTest
@testable import Shouxia

final class PickupRecognitionContractTests: XCTestCase {
    func testTimestampRoleCannotOverrideDirectPickupLabel() {
        for separator in [" ", "\n"] {
            let core = PickupRecognitionCore()
            let labelled = core.notifications(in: "取件码10-24" + separator + "17:33")[0]
            XCTAssertEqual(labelled.codes.map(\.value), ["10-24"])
            XCTAssertEqual(labelled.codes[0].decision, .accepted)
            let timeline = core.notifications(in: "已到北门驿站，10-24" + separator + "17:33")[0]
            XCTAssertTrue(timeline.codes.isEmpty)
            XCTAssertEqual(timeline.analysis.observations.first { $0.value == "10-24" }?.decision, .excluded(.otherNumberRole))
        }
    }

    func testConflictingAddressFieldsRequireCorrectionBeforeSelection() throws {
        for text in ["取件码1234，地址：北门驿站\n南门驿站", "取件码1234，取件地址：北门驿站\n取件地址：南门驿站"] {
            let blocks = PickupRecognitionCore().notifications(in: text)
            XCTAssertEqual(blocks.count, 1)
            XCTAssertNil(blocks[0].location)
            XCTAssertTrue(blocks[0].locationRequiresConfirmation)
            var review = PickupCandidateReview(candidates: try PickupSharedTextParser().candidates(from: text))
            let id = try XCTUnwrap(review.items.first?.id)
            review.setSelected(true, id: id)
            XCTAssertEqual(review.selectedCount, 0)
            try review.update(id: id, code: "1234", location: "北门驿站")
            XCTAssertEqual(try review.validatedSelection().first?.candidate.location, "北门驿站")
        }
    }

    func testWrappedAddressStaysInItsOwnNotification() throws {
        let text = "【中通】取件码1234，地址：桂树花\n园8号楼1单元102室内快递柜\n【圆通】取件码5678"
        let blocks = PickupRecognitionCore().notifications(in: text)
        XCTAssertEqual(blocks.count, 2)
        let parsed = try PickupParser().parseAll(text)
        XCTAssertEqual(parsed.map(\.code), ["1234", "5678"])
        XCTAssertEqual(parsed.map(\.location), ["桂树花园8号楼1单元102室内快递柜", nil])
    }

    func testTimelineDateAndUnlabelledRoomAreExcludedByRole() throws {
        for date in ["10-24", "10/24", "10.24"] {
            let text = "包裹已到北门驿站，\(date) 17:33，1单元1503，取件码5-2-9001"
            let analysis = PickupRecognitionCore().analyzeCodes(in: text.replacingOccurrences(of: "，取件码5-2-9001", with: ""), allowBareCode: false)
            XCTAssertTrue(analysis.candidates.isEmpty, text)
            XCTAssertEqual(analysis.observations.first { $0.value == "1503" }?.decision, .excluded(.otherNumberRole))
            XCTAssertEqual(try PickupParser().parseAll(text).map(\.code), ["5-2-9001"])
        }
        for code in ["10-24", "1503"] {
            XCTAssertEqual(try PickupParser().parse("已到北门驿站，取件码" + code).code, code)
        }
    }

    func testWrappedExplicitAddressKeepsLandmarkAndStopsAtScreenshotChrome() throws {
        for wrap in [false, true] {
            let detail = "示例二村丰巢柜边62栋快" + (wrap ? "\n" : "") + "递超市"
            let text = "【兔喜生活】您有包裹已到达示例二村北门62栋店，取件码为1-1-7001，地址：" + (wrap ? "\n" : "") + detail
            for automatic in [false, true] {
                let result = try PickupParser().parseAll(text, requiresLabel: automatic)
                XCTAssertEqual(result.map(\.location), ["示例二村丰巢柜边62栋快递超市"])
                XCTAssertFalse(result[0].locationRequiresConfirmation)
                XCTAssertEqual(result[0].unresolvedNotificationCount, 0)
            }
            let strings = (text + "\n十\n信息・短信").components(separatedBy: .newlines)
            let candidates = try ImagePickupExtractor().candidates(from: strings.enumerated().map { index, row in
                RecognizedTextLine(text: row, confidence: 0.95, minX: 0.1, midY: 0.9 - Double(index) * 0.03)
            })
            XCTAssertEqual(candidates.map(\.location), ["示例二村丰巢柜边62栋快递超市"])
            XCTAssertTrue(candidates[0].shouldSelectByDefault)
        }
        for detail in ["示例二村丰巢柜边63栋快递超市", "其他小区丰巢柜边62栋快递超市", "示例二村南门丰巢柜旁62栋快递超市"] {
            let result = try PickupParser().parse("已到示例二村北门62栋店，取件码1234，地址：" + detail)
            XCTAssertNil(result.location)
            XCTAssertTrue(result.locationRequiresConfirmation)
        }
    }

    func testPunctuatedPickupInstructionKeepsLockerLocationWithoutCompartment() throws {
        for comma in ["", "，", ",", "，\n"] {
            let text = "【快宝驿站】凭取件码028301" + comma + "前往示例家园10号楼1单元102室内快递柜1号柜快递柜14-19格口取您的包裹"
            for automatic in [false, true] {
                let result = try PickupParser().parseAll(text, requiresLabel: automatic)
                XCTAssertEqual(result.map(\.code), ["028301"])
                XCTAssertEqual(result.map(\.location), ["示例家园10号楼1单元102室内快递柜1号柜"])
                XCTAssertFalse(result[0].locationRequiresConfirmation)
            }
            XCTAssertEqual(try PickupSharedTextParser().candidates(from: text).map(\.location), ["示例家园10号楼1单元102室内快递柜1号柜"])
        }
    }

    func testLogisticsScreenshotKeepsPickupCardAndExcludesRecipientSection() throws {
        let strings = ["已放入代收点", "距收货地197米", "申通快递 000000000000001", "● 待取件", "• 10-24 17:33",
                       "【驿站】您的包裹已存放至【兔喜快递超市】，取件", "地址【示例花园北区4号楼店花园北区新.展开",
                       "示例花园北区4号楼店", "示例市花园北区新4号楼2单元106", "取件码5-2-9001", "复制",
                       "送至 示例路6号花园北区3号楼", "1单元1503", "号码保护中", "取件出示虚拟号＞"]
        let lines = strings.enumerated().map { index, row in
            RecognizedTextLine(text: row, confidence: 0.95, minX: 0.15, midY: 0.95 - Double(index) * 0.03, width: 0.65, height: 0.02)
        }
        let candidates = try ImagePickupExtractor().candidates(from: lines)
        XCTAssertEqual(candidates.map(\.code), ["5-2-9001"])
        XCTAssertEqual(candidates.map(\.location), ["示例花园北区4号楼店"])
        XCTAssertTrue(candidates[0].shouldSelectByDefault)
        XCTAssertEqual(candidates[0].unresolvedNotificationCount, 0)
    }

    func testScreenshotFilteringPreservesRealPickupAndMissingCode() throws {
        for text in ["送至 北门驿站，取件码1234", "待取件，取件码1234，取件地址：北门驿站"] {
            let result = try ImagePickupExtractor().candidates(from: [RecognizedTextLine(text: text, confidence: 0.95, minX: 0, midY: 0.5)])
            XCTAssertEqual(result.map(\.code), ["1234"])
        }
        let text = "【中通】已到北门驿站，取件码1234\n【圆通】已到南门驿站，取件码****"
        let result = try PickupParser().parseAll(text)
        XCTAssertEqual(result.map(\.code), ["1234"])
        XCTAssertEqual(result[0].unresolvedNotificationCount, 1)
        let truncated = try PickupParser().parse("取件地址：北门驿站…展开，取件码1234")
        XCTAssertNil(truncated.location)
        let complete = try PickupParser().parse("取件地址：北门驿站请及时取件…展开，取件码1234")
        XCTAssertEqual(complete.location, "北门驿站")
    }

    func testCommaListPreservesFailedItemsAndContinuesToLaterCodes() {
        for (item, reason) in [("****", PickupRecognitionCore.Exclusion.unreadable),
                               ("××", .unreadable), ("12", .invalidFormat)] {
            let text = "取件码1-2-3001，\(item)，1-2-3002，已到北门驿站"
            let analysis = PickupRecognitionCore().notifications(in: text)[0].analysis
            XCTAssertEqual(analysis.candidates.map(\.value), ["1-2-3001", "1-2-3002"], text)
            XCTAssertTrue(analysis.hasUnresolved, text)
            XCTAssertEqual(analysis.observations.first { $0.value == item }?.decision,
                           .excluded(reason), text)
        }
    }

    func testMissingListItemRemainsVisibleWithoutSwallowingLaterCodes() throws {
        let text = "【中通】取件码1234、56****、9012，已到北门驿站"
        let analysis = PickupRecognitionCore().notifications(in: text)[0].analysis
        XCTAssertEqual(analysis.candidates.map(\.value), ["1234", "9012"])
        XCTAssertTrue(analysis.hasUnresolved)
        XCTAssertEqual(analysis.observations.first { $0.value == "56****" }?.decision, .excluded(.unreadable))
        for automatic in [false, true] {
            let items = try PickupParser().parseAll(text, requiresLabel: automatic)
            XCTAssertEqual(items.map(\.code), ["1234", "9012"])
            XCTAssertEqual(items.first?.unresolvedNotificationCount, 1)
        }
    }

    func testUnreadableCorrectionCannotRevivePreviousCode() throws {
        for marker in ["更正为", "更新为", "改为", "换为"] {
            for value in ["56****", "＊＊＊＊", "（****）", ""] {
                let text = "取件码1234，" + marker + value
                let notification = PickupRecognitionCore().notifications(in: text)[0]
                XCTAssertTrue(notification.codes.isEmpty, text)
                XCTAssertTrue(notification.unresolved, text)
                XCTAssertEqual(notification.analysis.observations.first?.decision, .excluded(.superseded), text)
                XCTAssertThrowsError(try PickupParser().parseAll(text), text)
            }
        }
        for text in ["取件码12****，更正为5678", "旧取件码12****，新取件码5678"] {
            let result = try PickupParser().parseAll(text)
            XCTAssertEqual(result.map(\.code), ["5678"])
            XCTAssertEqual(result.first?.unresolvedNotificationCount, 0, text)
        }
    }

    func testCodeDecisionDistinguishesReviewFromMissingInformation() throws {
        let notification = PickupRecognitionCore().notifications(in: "取件码8291…")[0]
        XCTAssertTrue(notification.requiresReview)
        XCTAssertFalse(notification.analysis.hasUnresolved)
        XCTAssertEqual(notification.codes.first?.decision, .requiresReview(.truncated))
        // The review screen already shows this candidate. Correcting it must not leave
        // an unrelated missing-notification warning attached to the saved code.
        let candidates = try PickupSharedTextParser().candidates(from: "取件码8291…")
        var review = PickupCandidateReview(candidates: candidates)
        try review.update(id: review.items[0].id, code: "829146", location: "北门驿站")
        let corrected = try review.validatedSelection()[0].candidate
        XCTAssertEqual(corrected.unresolvedNotificationCount, 0)
        XCTAssertNil(corrected.reviewIssue)
    }

    func testContextNumbersRetainTheirExclusionReason() {
        let text = "【菜鸟】尾号1234的包裹已到北门驿站，请及时取件"
        let analysis = PickupRecognitionCore().notifications(in: text)[0].analysis
        XCTAssertEqual(analysis.observations.first { $0.value == "1234" }?.decision, .excluded(.otherNumberRole))
        XCTAssertTrue(analysis.candidates.isEmpty)
    }

    func testUnsafeAutomaticInputsNeverCreateStoredRecords() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("records.json")
        let repository = PickupRepository(fileURL: file)
        for text in ["【菜鸟】尾号1234的包裹已到北门驿站，请及时取件",
                     "取件码1234，更正为56****", "取件码1234＊＊＊＊"] {
            do {
                _ = try await repository.importText(text, source: .smsAutomation)
                XCTFail("Unsafe input saved: " + text)
            } catch is PickupImportError { }
        }
        let records = try await repository.records()
        XCTAssertTrue(records.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let result = try await repository.importText("取件码1234、56****、9012", source: .smsAutomation)
        XCTAssertEqual(result.addedRecords.map(\.code), ["1234", "9012"])
        XCTAssertEqual(result.unresolvedCount, 1)
        XCTAssertNotNil(result.partialMessage)
    }
}

final class PickupParserTests: XCTestCase {
    private let parser = PickupParser()
    private let imageExtractor = ImagePickupExtractor()
    private let imageBatchMerger = ImagePickupBatchMerger()

    func testParsesZTOSharedLabelCodeListAndLocation() throws {
        let text = "【中通快递】您有2个包裹在老六号楼（新4号楼）二单元106妈妈驿站，取货码9-4-0178、5-1-2889"
        for requiresLabel in [false, true] {
            let results = try parser.parseAll(text, requiresLabel: requiresLabel)
            XCTAssertEqual(results.map(\.code), ["9-4-0178", "5-1-2889"])
            XCTAssertEqual(results.map(\.location), Array(repeating: "老六号楼（新4号楼）二单元106妈妈驿站", count: 2))
            XCTAssertEqual(results.map(\.platform), ["中通", "中通"])
            XCTAssertEqual(Set(results.map(\.fingerprint)).count, 2)
        }
    }

    func testLabelledListsSupportSeparatorsAndDeduplicateCodes() throws {
        for separator in ["、", "，", ", "] {
            let results = try parser.parseAll("取货码9-4-0178" + separator + "5-1-2889" + separator + "9-4-0178")
            XCTAssertEqual(results.map(\.code), ["9-4-0178", "5-1-2889"])
        }
        XCTAssertEqual(try parser.parseAll("取件码829146、729915").map(\.code), ["829146", "729915"])
        XCTAssertEqual(try parser.parseAll("取件码A-12-08、b-23-09").map(\.code), ["A-12-08", "B-23-09"])
        XCTAssertEqual(try parser.parseAll("取货码9-4-0178、取货码5-1-2889").map(\.code), ["9-4-0178", "5-1-2889"])
    }

    func testLabelledListDoesNotCollectPhoneTrackingOrAddressNumbers() throws {
        for suffix in ["、13800138000", "，76543210987654", "，106妈妈驿站", "，客服电话13800138000"] {
            XCTAssertEqual(try parser.parseAll("取货码9-4-0178、5-1-2889" + suffix).map(\.code), ["9-4-0178", "5-1-2889"])
        }
        XCTAssertThrowsError(try parser.parseAll("验证码829146、729915", requiresLabel: true))
        XCTAssertThrowsError(try parser.parseAll("   "))
    }

    func testParsesCainiaoNotification() throws {
        let result = try parser.parse("【菜鸟驿站】您的包裹已到北门菜鸟驿站，取件码3-2-4012，请凭码取件。")

        XCTAssertEqual(result.code, "3-2-4012")
        XCTAssertEqual(result.location, "北门菜鸟驿站")
        XCTAssertEqual(result.platform, "菜鸟")
    }

    func testParsesFengchaoNotification() throws {
        let result = try parser.parse("【丰巢】快件已存入1号柜，取件码829146，请及时领取。")

        XCTAssertEqual(result.code, "829146")
        XCTAssertEqual(result.location, "1号柜")
        XCTAssertEqual(result.platform, "丰巢")
    }

    func testParsesFengchaoCodeBeforeLocationNotification() throws {
        let result = try parser.parse(
            "【丰巢】凭取件码81234567至云朵大厦北侧丰巢柜1号柜取件。快递员及畅存规则p.fcbox.com/demo"
        )

        XCTAssertEqual(result.code, "81234567")
        XCTAssertEqual(result.location, "云朵大厦北侧丰巢柜1号柜")
        XCTAssertEqual(result.platform, "丰巢")
    }

    func testFengchaoHeaderIsNotUsedAsLocation() throws {
        let result = try parser.parse("丰巢】凭取件码81234567取件。")

        XCTAssertEqual(result.code, "81234567")
        XCTAssertNil(result.location)
        XCTAssertEqual(result.platform, "丰巢")
    }

    func testParsesShelfCode() throws {
        let result = try parser.parse("您的快递已到幸福里快递超市，货架号A-12-08，取件码6688。")

        XCTAssertEqual(result.code, "6688")
        XCTAssertEqual(result.location, "幸福里快递超市")
    }

    func testParsesJingdongAlphanumericCode() throws {
        let result = try parser.parse("【京东物流】包裹送至东区代收点，取件码为JD-9321，请及时领取。")

        XCTAssertEqual(result.code, "JD-9321")
        XCTAssertEqual(result.location, "东区代收点")
        XCTAssertEqual(result.platform, "京东")
    }

    func testParsesPostalServiceStation() throws {
        let result = try parser.parse("【邮政】您的邮件已到达东门邮政综合服务站，请凭取件码 5-18-662 领取。")

        XCTAssertEqual(result.code, "5-18-662")
        XCTAssertEqual(result.location, "东门邮政综合服务站")
        XCTAssertEqual(result.platform, "邮政")
    }

    func testParsesPickupCodeWithoutLocation() throws {
        let result = try parser.parse("包裹已到，请使用领取码：P668899 完成取件。")

        XCTAssertEqual(result.code, "P668899")
        XCTAssertNil(result.location)
    }

    func testPrefersLabelledCodeOverPhoneNumber() throws {
        let result = try parser.parse("客服电话 13800138000，您的取件码为729915，请及时领取。")

        XCTAssertEqual(result.code, "729915")
    }

    func testRejectsTextWithoutPickupCode() {
        XCTAssertThrowsError(try parser.parse("您的快递正在运输中，请耐心等待。")) { error in
            XCTAssertEqual(error as? PickupImportError, .missingCode)
        }
    }

    func testAutomaticClipboardRequiresExplicitPickupCodeCue() {
        XCTAssertThrowsError(
            try parser.parseAutomaticClipboard("【登录提醒】验证码 829146，5 分钟内有效。")
        ) { error in
            XCTAssertEqual(error as? PickupImportError, .missingCode)
        }
        XCTAssertThrowsError(
            try parser.parseAutomaticClipboard("829146")
        ) { error in
            XCTAssertEqual(error as? PickupImportError, .missingCode)
        }
        XCTAssertThrowsError(
            try parser.parseAutomaticClipboard("取件码已失效，请输入登录验证码 829146")
        ) { error in
            XCTAssertEqual(error as? PickupImportError, .missingCode)
        }
    }

    func testAutomaticClipboardAcceptsExplicitPickupCodeCue() throws {
        let result = try parser.parseAutomaticClipboard(
            "【丰巢】快件已存入1号柜，取件码829146，请及时领取。"
        )

        XCTAssertEqual(result.code, "829146")
    }

    func testManualParsingAcceptsBareSixAndEightDigitCodes() throws {
        XCTAssertEqual(try parser.parse("829146").code, "829146")
        XCTAssertEqual(try parser.parse("82914657").code, "82914657")
    }

    func testFingerprintIgnoresWhitespace() throws {
        let first = try parser.parse("取件码 123456，已到 北门菜鸟驿站")
        let second = try parser.parse("取件码123456，已到北门菜鸟驿站")

        XCTAssertEqual(first.fingerprint, second.fingerprint)
    }

    func testImageExtractorRecognizesSharedLabelCodesOnOneLine() throws {
        let candidates = try imageExtractor.candidates(from: [imageLine(
            "【中通快递】您有2个包裹在老六号楼（新4号楼）二单元106妈妈驿站，取货码9-4-0178、5-1-2889"
        )])
        XCTAssertEqual(candidates.map(\.code), ["9-4-0178", "5-1-2889"])
        XCTAssertEqual(candidates.map(\.location), Array(repeating: "老六号楼（新4号楼）二单元106妈妈驿站", count: 2))
        XCTAssertTrue(candidates.allSatisfy(\.isHighConfidence))
        let spaced = try imageExtractor.candidates(from: [imageLine("取货码9 - 4 - 0178、5 - 1 - 2889，电话13800138000")])
        XCTAssertEqual(spaced.map(\.code), ["9-4-0178", "5-1-2889"])
    }

    func testImageExtractorPrefersLabelledPickupCodeAndSanitizesPrivateText() throws {
        let lines = [
            imageLine("中通快递 76543210987654"),
            imageLine("待取件 今天 11:20"),
            imageLine("幸福家园北门驿站"),
            imageLine("幸福家园8号楼2单元106"),
            imageLine("取件码：12-4-6789"),
            imageLine("快件已由快递员 13912345678 送达代收点"),
        ]

        let candidates = try imageExtractor.candidates(from: lines)

        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidates[0].code, "12-4-6789")
        XCTAssertEqual(candidates[0].location, "幸福家园北门驿站")
        XCTAssertEqual(candidates[0].platform, "中通")
        XCTAssertTrue(candidates[0].isHighConfidence)
        XCTAssertFalse(candidates[0].sanitizedImportText.contains("76543210987654"))
        XCTAssertFalse(candidates[0].sanitizedImportText.contains("13912345678"))
        XCTAssertFalse(candidates[0].sanitizedImportText.contains("2单元106"))
    }

    func testImageExtractorReturnsMultipleLabelledCodesForReview() throws {
        let lines = [
            imageLine("北门菜鸟驿站"),
            imageLine("取件码 3-2-4012"),
            imageLine("北门菜鸟驿站"),
            imageLine("取件码 8-5-2031"),
        ]

        let candidates = try imageExtractor.candidates(from: lines)

        XCTAssertEqual(candidates.map(\.code), ["3-2-4012", "8-5-2031"])
        XCTAssertTrue(candidates.allSatisfy(\.isHighConfidence))
    }

    func testImageExtractorJoinsFengchaoLocationSplitAcrossLines() throws {
        let candidates = try imageExtractor.candidates(
            from: [
                imageLine("【丰巢】凭取件码81234567至云"),
                imageLine("朵大厦北侧丰巢柜1号柜取件。"),
                imageLine("快递员及畅存规则p.fcbox.com/demo"),
                imageLine("【丰巢】凭取件码87654321至"),
                imageLine("云朵大厦北侧丰巢柜1号柜取件。"),
            ]
        )

        XCTAssertEqual(candidates.map(\.code), ["81234567", "87654321"])
        XCTAssertEqual(
            candidates.map(\.location),
            ["云朵大厦北侧丰巢柜1号柜", "云朵大厦北侧丰巢柜1号柜"]
        )
        XCTAssertTrue(candidates.allSatisfy { $0.platform == "丰巢" })
        XCTAssertTrue(candidates.allSatisfy(\.isHighConfidence))
    }

    func testImageCandidateWithoutLocationRequiresReview() throws {
        let candidate = try XCTUnwrap(
            imageExtractor.candidates(from: [imageLine("丰巢 取件码 829146")]).first
        )

        XCTAssertEqual(candidate.platform, "丰巢")
        XCTAssertNil(candidate.location)
        XCTAssertFalse(candidate.isHighConfidence)
    }

    func testImageBatchMergerPreservesMissingContextAndDistinctLocations() {
        let first = ImagePickupCandidate(
            code: "3-2-8309",
            location: nil,
            platform: nil,
            confidence: 0.91,
            isLabelled: true
        )
        let overlapping = ImagePickupCandidate(
            code: "3-2-8309",
            location: "北门驿站",
            platform: "淘宝",
            confidence: 0.82,
            isLabelled: true
        )
        let other = ImagePickupCandidate(
            code: "11-2-1755",
            location: nil,
            platform: "淘宝",
            confidence: 0.88,
            isLabelled: true
        )

        let merged = imageBatchMerger.merge([[first, other], [overlapping]])

        XCTAssertEqual(merged.map(\.code), ["3-2-8309", "11-2-1755", "3-2-8309"])
        XCTAssertNil(merged.first?.location)
        XCTAssertEqual(merged.last?.location, "北门驿站")
        XCTAssertEqual(imageBatchMerger.merge([[overlapping], [overlapping]]).count, 1)
    }

    func testImageExtractorMarksUnlabelledHyphenCodeForConfirmation() throws {
        let candidates = try imageExtractor.candidates(
            from: [imageLine("请到北门驿站领取 7-3-0912")]
        )

        XCTAssertEqual(candidates.map(\.code), ["7-3-0912"])
        XCTAssertFalse(candidates[0].isHighConfidence)
    }

    func testImageExtractorRejectsTrackingAndPhoneNumbersWithoutPickupCode() {
        let lines = [
            imageLine("中通快递 运单号 76543210987654"),
            imageLine("物流电话 13912345678"),
        ]

        XCTAssertThrowsError(try imageExtractor.candidates(from: lines)) { error in
            XCTAssertEqual(
                error as? ImagePickupRecognitionError,
                .noPickupCode
            )
        }
    }

    func testRealImageOCRFixtureWhenProvided() async throws {
        guard let fixturePath = ProcessInfo.processInfo.environment[
            "SHOUXIA_OCR_FIXTURE"
        ] else {
            throw XCTSkip("Set SHOUXIA_OCR_FIXTURE to run a real-image OCR check")
        }

        let data = try Data(contentsOf: URL(fileURLWithPath: fixturePath))
        let lines = try await ImageTextRecognizer().recognize(in: data)
        let candidates = try imageExtractor.candidates(from: lines)

        let code = try XCTUnwrap(candidates.first?.code)
        XCTAssertNotNil(
            code.range(
                of: #"^\d{1,3}-\d{1,3}-\d{3,4}$"#,
                options: .regularExpression
            )
        )
        XCTAssertEqual(candidates.first?.platform, "中通")
        XCTAssertTrue(candidates.first?.isHighConfidence ?? false)
        let sanitizedText = try XCTUnwrap(candidates.first?.sanitizedImportText)
        XCTAssertNil(
            sanitizedText.range(
                of: #"\b\d{11,}\b"#,
                options: .regularExpression
            )
        )
    }

    func testRealOverlappingImageBatchWhenProvided() async throws {
        guard let fixtureList = ProcessInfo.processInfo.environment[
            "SHOUXIA_OCR_BATCH_FIXTURES"
        ],
        let expectedList = ProcessInfo.processInfo.environment[
            "SHOUXIA_OCR_BATCH_EXPECTED_CODES"
        ] else {
            throw XCTSkip(
                "Set SHOUXIA_OCR_BATCH_FIXTURES and SHOUXIA_OCR_BATCH_EXPECTED_CODES to run a real batch OCR check"
            )
        }

        let fixturePaths = fixtureList.split(separator: "|").map(String.init)
        let expectedCodes = Set(expectedList.split(separator: ",").map(String.init))
        var groups: [[ImagePickupCandidate]] = []

        for path in fixturePaths {
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            let lines = try await ImageTextRecognizer().recognize(in: data)
            groups.append(try imageExtractor.candidates(from: lines))
        }

        let merged = imageBatchMerger.merge(groups)
        XCTAssertEqual(Set(merged.map(\.code)), expectedCodes)
        XCTAssertEqual(merged.count, expectedCodes.count)
    }

    func testRejectsIncidentalNumbersMasksAndUnknownCredentials() {
        let negatives = [
            "手机尾号2635，快递已到东门驿站，咨询13000000000",
            "2026-10-15 18:30，包裹到了，请到南门门卫室领取。",
            "【菜鸟】登录验证码583920，客服电话951966。",
            "快递暂存星河苑3-2-4012室，请联系门卫。",
            "【丰巢】取件码829***，已到北门丰巢柜",
            "【丰巢】取件码XX，已到北门丰巢柜",
            "【京东物流】凭手机尾号2635到东门便利店取件。",
            "请凭取件码到北门驿站领取，点击链接查看取件码",
        ]
        for text in negatives {
            XCTAssertThrowsError(try parser.parseAll(text), text)
            XCTAssertThrowsError(try parser.parseAll(text, requiresLabel: true), text)
            XCTAssertThrowsError(try PickupSharedTextParser().candidates(from: text), text)
            XCTAssertThrowsError(try imageExtractor.candidates(from: text.components(separatedBy: .newlines).map { imageLine($0) }), text)
        }
    }

    func testLabelRowSkipsPhoneTailAndListEndsBeforePostfixRole() throws {
        let text = "北门驿站\n取件码\n手机尾号2635\n829146"
        XCTAssertEqual(try parser.parseAll(text).map(\.code), ["829146"])
        let candidates = try imageExtractor.candidates(from: text.components(separatedBy: .newlines).map { imageLine($0) })
        XCTAssertEqual(candidates.map(\.code), ["829146"])
        XCTAssertEqual(candidates.first?.location, "北门驿站")
        XCTAssertEqual(try parser.parseAll("取件码829146，2635为手机尾号").map(\.code), ["829146"])
        XCTAssertEqual(try parser.parseAll("取件码A-1-26-11，手机尾号2635").map(\.code), ["A-1-26-11"])
    }

    func testImplicitInstructionsPreserveWholeAlphanumericCodes() throws {
        for (text, code, location) in [
            ("【极兔速递】请凭A-12-08到晨光便利店取包裹，电话13000000000", "A-12-08", "晨光便利店"),
            ("【快递超市】你的中国邮政己到样例园绿色果园，请凭Y820078来取，联系电话13000000000", "Y820078", "样例园绿色果园"),
            ("【兔喜生活】您的快件已到辉码生鲜超市店,请您取件时佩戴好口罩,凭2-2-4071及时取件", "2-2-4071", "辉码生鲜超市店"),
        ] {
            let parsed = try parser.parseAll(text, requiresLabel: true)
            XCTAssertEqual(parsed.map(\.code), [code])
            XCTAssertEqual(parsed.first?.location, location)
            XCTAssertEqual(try PickupSharedTextParser().candidates(from: text).first?.code, code)
            XCTAssertEqual(try imageExtractor.candidates(from: [imageLine(text)]).first?.code, code)
        }
    }

    func testPickupInstructionsAcceptTiHuoAcrossEntrypoints() throws {
        // Sanitized counterpart of the reported SMS: the parcel suffix is not the pickup code.
        for instruction in ["凭11-4-7319提货", "凭11-4-7319尽快提货", "提货 11-4-7319",
                            "凭11-4-7319提取包裹", "凭：11-4-7319取件", "取件密码11-4-7319", "提取码11-4-7319"] {
            let text = "【极兔速递】7319包裹已到样例市春风家园快递站，" + instruction
            for automatic in [false, true] {
                let results = try parser.parseAll(text, requiresLabel: automatic)
                XCTAssertEqual(results.map(\.code), ["11-4-7319"])
                XCTAssertEqual(results.first?.location, "样例市春风家园快递站")
                XCTAssertEqual(results.first?.platform, "极兔")
            }
            let shared = try PickupSharedTextParser().candidates(from: text)
            XCTAssertEqual(shared.map(\.code), ["11-4-7319"])
            XCTAssertEqual(shared.first?.location, "样例市春风家园快递站")
            let image = try imageExtractor.candidates(from: [imageLine(text)])
            XCTAssertEqual(image.map(\.code), ["11-4-7319"])
            XCTAssertEqual(image.first?.location, "样例市春风家园快递站")
        }
        let wrapped = ["【极兔速递】7319包裹已到样", "例市春风家园快递站，凭", "11-4-7319提货"]
        let image = try imageExtractor.candidates(from: wrapped.map { imageLine($0) })
        XCTAssertEqual(image.map(\.code), ["11-4-7319"])
        XCTAssertEqual(image.first?.location, "样例市春风家园快递站")
        XCTAssertEqual(image.first?.platform, "极兔")
    }

    func testTiHuoInstructionsStillRejectNonCodesAcrossEntrypoints() {
        for text in [
            "【极兔速递】7319包裹已到北门快递站，请及时提货",
            "【极兔速递】包裹已到北门快递站，凭13800138000提货",
            "【极兔速递】包裹已到北门快递站，凭7319****提货",
            "【极兔速递】包裹已到北门快递站，凭7319已作废，请勿提货",
            "快递会员活动，提货 7319 元红包",
        ] {
            XCTAssertThrowsError(try parser.parseAll(text), text)
            XCTAssertThrowsError(try parser.parseAll(text, requiresLabel: true), text)
            XCTAssertThrowsError(try PickupSharedTextParser().candidates(from: text), text)
            XCTAssertThrowsError(try imageExtractor.candidates(from: [imageLine(text)]), text)
        }
    }

    func testNewPickupLabelsPreserveObsoleteAndNumberRoleExclusions() throws {
        for label in ["取件密码", "提取码"] {
            for text in ["旧\(label)7319", "\(label)7319已作废", "\(label)13800138000", "\(label)7319为手机尾号"] {
                XCTAssertThrowsError(try parser.parseAll(text), text)
                XCTAssertThrowsError(try PickupSharedTextParser().candidates(from: text), text)
                XCTAssertThrowsError(try imageExtractor.candidates(from: [imageLine(text)]), text)
            }
        }
    }

    func testCodeContinuationRequiresReviewInsteadOfSavingPrefix() throws {
        let text = "【极兔速递】包裹已到北门快递站，取件码11-4-73\n19"
        for automatic in [false, true] {
            XCTAssertThrowsError(try parser.parseAll(text, requiresLabel: automatic)) { error in
                XCTAssertEqual(error as? PickupImportError, .ambiguousCode)
            }
        }
        for candidates in [try PickupSharedTextParser().candidates(from: text),
                           try imageExtractor.candidates(from: text.components(separatedBy: .newlines).map { imageLine($0) })] {
            XCTAssertEqual(candidates.first?.reviewIssue, .truncated)
            XCTAssertEqual(candidates.first?.shouldSelectByDefault, false)
        }
    }

    func testUnrecognizedPickupInstructionPreservesPartialResultWarning() throws {
        let text = "【极兔速递】取件码1234\n【圆通速递】包裹已到南门快递站，凭****提货"
        for automatic in [false, true] {
            let results = try parser.parseAll(text, requiresLabel: automatic)
            XCTAssertEqual(results.map(\.code), ["1234"])
            XCTAssertEqual(results.first?.unresolvedNotificationCount, 1)
        }
        for candidates in [try PickupSharedTextParser().candidates(from: text),
                           try imageExtractor.candidates(from: text.components(separatedBy: .newlines).map { imageLine($0) })] {
            XCTAssertEqual(candidates.map(\.code), ["1234"])
            XCTAssertEqual(candidates.first?.unresolvedNotificationCount, 1)
        }
    }

    func testContextualCandidatesSupportNumericShelfAndMixedCodesWithoutFixedSentence() throws {
        for code in ["0012", "01234", "829146", "0829146", "12345678", "11-4-7319", "A1234"] {
            let text = "【中通快递】您的包裹已到北门驿站，\(code)，请及时取件。"
            for automatic in [false, true] {
                XCTAssertEqual(try parser.parseAll(text, requiresLabel: automatic).map(\.code), [code], text)
            }
            XCTAssertEqual(try PickupSharedTextParser().candidates(from: text).map(\.code), [code], text)
            XCTAssertEqual(try imageExtractor.candidates(from: [imageLine(text)]).map(\.code), [code], text)
        }
    }

    func testContextualCandidatesExcludeCompleteNumberRolesBeforeChoosingCode() throws {
        let text = "【中通快递】7319包裹已到北门驿站，829146，请及时取件。日期2026-10-17 12:50，手机+86 138 0013 8000，电话010-12345678，客服电话400-123-4567，运单号YT12345678，手机尾号2635，距离1200米，费用1234元，帮助https://example.invalid/5678\n中通快递 YT1234567890123\n收 样例小区3号楼1单元1503"
        XCTAssertEqual(try parser.parseAll(text).map(\.code), ["829146"])
        XCTAssertEqual(try parser.parseAll(text, requiresLabel: true).map(\.code), ["829146"])
        XCTAssertEqual(try PickupSharedTextParser().candidates(from: text).map(\.code), ["829146"])
        XCTAssertEqual(try imageExtractor.candidates(from: [imageLine(text)]).map(\.code), ["829146"])
        for phone in ["13800138000", "+8613800138000", "138 0013 8000", "1380 0138 000", "138-0013-8000", "010-12345678", "400-123-4567"] {
            let text = "【中通快递】包裹已到北门驿站，取件码\(phone)"
            XCTAssertThrowsError(try parser.parseAll(text), text)
            if phone.contains("-") {
                for candidates in [try PickupSharedTextParser().candidates(from: text),
                                   try imageExtractor.candidates(from: [imageLine(text)])] {
                    XCTAssertEqual(candidates.first?.reviewIssue, .phoneLike)
                    XCTAssertFalse(candidates.first?.shouldSelectByDefault ?? true)
                }
            } else {
                XCTAssertThrowsError(try PickupSharedTextParser().candidates(from: text), text)
                XCTAssertThrowsError(try imageExtractor.candidates(from: [imageLine(text)]), text)
            }
        }
    }

    func testContextualCandidatesDoNotInventCodesFromIncidentalNumbers() {
        for text in [
            "【中通快递】7319包裹已到北门驿站，请及时取件",
            "【中通快递】包裹已到北门驿站，2026-10-17 12:50，手机138 0013 8000",
            "【中通快递】包裹已到北门驿站，手机尾号2635，运单尾号829146",
            "【中通快递】包裹已到北门驿站，订单号12345678，电话951966",
            "【中通快递】包裹已到北门驿站，138 xxxx 8000，请及时取件",
            "【中通快递】包裹已到北门驿站，距离1200米，地址1234号楼5678室",
            "【中通快递】包裹已到北门驿站，https://example.invalid/829146",
            "【中通快递】包裹已到北门驿站，829***，请及时取件",
            "【中通快递】包裹已到北门驿站，****829146，请及时取件",
            "快递会员活动，领取829146积分，奖励已到账",
            "您的余额829146元已到账",
        ] {
            XCTAssertThrowsError(try parser.parseAll(text), text)
            XCTAssertThrowsError(try parser.parseAll(text, requiresLabel: true), text)
            XCTAssertThrowsError(try PickupSharedTextParser().candidates(from: text), text)
            XCTAssertThrowsError(try imageExtractor.candidates(from: [imageLine(text)]), text)
        }
    }

    func testUnlabelledMultipleNumbersRequireConfirmationRatherThanGuessing() throws {
        let text = "【中通快递】包裹已到北门驿站，829146，2635，请及时取件"
        XCTAssertThrowsError(try parser.parseAll(text))
        XCTAssertThrowsError(try parser.parseAll(text, requiresLabel: true))
        let candidates = try PickupSharedTextParser().candidates(from: text)
        XCTAssertEqual(candidates.map(\.code), ["829146", "2635"])
        XCTAssertTrue(candidates.allSatisfy { $0.reviewIssue != nil && !$0.shouldSelectByDefault })
        var review = PickupCandidateReview(candidates: candidates)
        let first = try XCTUnwrap(review.items.first)
        review.setSelected(true, id: first.id)
        XCTAssertEqual(try review.validatedSelection().map { $0.candidate.code }, ["829146"])
    }

    func testSameNotificationRetainsMissingCodeWarningAlongsideValidCode() throws {
        for suffix in ["取件码****", "凭****提货"] {
            let text = "【中通快递】取件码1234，" + suffix
            XCTAssertEqual(try parser.parse(text).code, "1234")
            XCTAssertEqual(try parser.parse(text).unresolvedNotificationCount, 1)
            XCTAssertEqual(try PickupSharedTextParser().candidates(from: text).first?.unresolvedNotificationCount, 1)
            XCTAssertEqual(try imageExtractor.candidates(from: [imageLine(text)]).first?.unresolvedNotificationCount, 1)
        }
        for text in ["取件码1234，请凭码取件", "取件码1234，取件码1234", "原取件码5678已作废，新取件码1234"] {
            XCTAssertEqual(try parser.parse(text).unresolvedNotificationCount, 0, text)
        }
        for suffix in ["取件码8291…", "取件码829146或2635"] {
            let text = "取件码1234，" + suffix
            XCTAssertEqual(try parser.parseAll(text).map(\.code), ["1234"])
            XCTAssertEqual(try parser.parse(text).unresolvedNotificationCount, 1)
        }
    }

    func testSpacedLabelsAndParenthesesPreserveNumericCodes() throws {
        for label in ["取 件 码", "提 货 码", "领 取 码", "提 取 码", "取 件 密 码"] {
            let text = "【中通】包裹已到北门驿站，\(label)（001234）"
            XCTAssertEqual(try parser.parse(text).code, "001234", text)
            XCTAssertEqual(try PickupSharedTextParser().candidates(from: text).first?.code, "001234", text)
            XCTAssertEqual(try imageExtractor.candidates(from: [imageLine(text)]).first?.code, "001234", text)
        }
    }

    func testLongLabelledMixedCodeIsNotExcludedAsTrackingByLengthAlone() throws {
        for code in ["A123456789", "A13800138000", "A01012345678", "13800138000A", "01012345678A"] {
            let text = "【中通】包裹已到北门驿站，取件码" + code
            XCTAssertEqual(try parser.parse(text).code, code)
            XCTAssertEqual(try PickupSharedTextParser().candidates(from: text).first?.code, code)
            XCTAssertEqual(try imageExtractor.candidates(from: [imageLine(text)]).first?.code, code)
        }
    }

    func testNumericCodeWithInternalSpaceCannotSilentlySavePrefix() throws {
        let text = "【中通】包裹已到北门驿站，取件码1234 56"
        XCTAssertThrowsError(try parser.parse(text))
        let candidate = try XCTUnwrap(PickupSharedTextParser().candidates(from: text).first)
        XCTAssertEqual(candidate.reviewIssue, .truncated)
        XCTAssertFalse(candidate.shouldSelectByDefault)
    }

    func testAllEntrypointsNormalizeFullWidthQuotesAndOCRWraps() throws {
        for text in ["【丰巢】取件码８２９１４６，已到北门丰巢柜", "【丰巢】凭取件码「829146」至北门丰巢柜取件"] {
            XCTAssertEqual(try parser.parse(text).code, "829146")
            XCTAssertEqual(try PickupSharedTextParser().candidates(from: text).first?.code, "829146")
            XCTAssertEqual(try imageExtractor.candidates(from: [imageLine(text)]).first?.code, "829146")
        }
        XCTAssertEqual(try parser.parse("取\n件码041327").code, "041327")
        XCTAssertEqual(try parser.parse("取件码12-\n4-6789至北门1号柜取件").code, "12-4-6789")
        XCTAssertEqual(try parser.parse("取件码３－２－４０１２").code, "3-2-4012")
    }

    func testMultipleNotificationsKeepTheirOwnCompanyAndLocationAcrossEntrypoints() throws {
        let text = "【中通】已到北门菜鸟驿站\n取件码1234\n【圆通】请凭1234到南门便利店取件\n【德邦】取件码829146"
        let parsed = try parser.parseAll(text)
        XCTAssertEqual(parsed.map(\.code), ["1234", "1234", "829146"])
        XCTAssertEqual(parsed.map(\.location), ["北门菜鸟驿站", "南门便利店", nil])
        XCTAssertEqual(parsed.map(\.platform), ["中通", "圆通", "德邦"])
        XCTAssertEqual(Set(parsed.map(\.fingerprint)).count, 3)
        let shared = try PickupSharedTextParser().candidates(from: text)
        let images = try imageExtractor.candidates(from: text.components(separatedBy: .newlines).map { imageLine($0) })
        XCTAssertEqual(shared.map(\.location), parsed.map(\.location))
        XCTAssertEqual(images.map(\.location), parsed.map(\.location))
        XCTAssertEqual(images.map(\.platform), parsed.map(\.platform))
        XCTAssertEqual(Set(shared.map(\.id)).count, 3)
    }

    func testDirectorySeparatesRolesAndNeverInfersCourierFromStationOwner() {
        XCTAssertEqual(PickupDirectory.roles(in: "【妈妈驿站】您的中通包裹已到北门妈妈驿站").courier, "中通")
        XCTAssertEqual(PickupDirectory.roles(in: "【妈妈驿站】您的包裹已到北门妈妈驿站").courier, nil)
        XCTAssertEqual(PickupDirectory.roles(in: "【菜鸟】您的韵达2635包裹到东门超市").service, "菜鸟")
        XCTAssertEqual(PickupDirectory.roles(in: "【菜鸟】您的韵达2635包裹到东门超市").courier, "韵达")
        XCTAssertNil(PickupDirectory.roles(in: "淘宝 天猫 拼多多 京东订单 JD-9321").displayName)
        XCTAssertNil(PickupDirectory.roles(in: "已到北门圆通速递").courier)
        XCTAssertNil(PickupDirectory.roles(in: "中通或圆通，尚未确认").courier)
    }

    func testCodeBeforeLocationAcrossRowsAndConflictingEvidence() throws {
        let text = "【丰巢】取件码829146\n已到北门丰巢柜"
        XCTAssertEqual(try parser.parse(text).location, "北门丰巢柜")
        XCTAssertEqual(try imageExtractor.candidates(from: text.components(separatedBy: .newlines).map { imageLine($0) }).first?.location, "北门丰巢柜")
        XCTAssertThrowsError(try parser.parse("取件码1234或5678，请确认后领取"))
        XCTAssertNil(PickupDirectory.roles(in: "【中通】您的顺丰包裹已到北门驿站").courier)
        XCTAssertEqual(try parser.parse("取件码ABXX1234").code, "ABXX1234")
    }

    func testIndependentNotificationsOnOneLineKeepBothSameCodes() throws {
        let results = try parser.parseAll("已到北门驿站，取件码1234；已到南门便利店，取件码1234")
        XCTAssertEqual(results.map(\.location), ["北门驿站", "南门便利店"])
        XCTAssertEqual(results.map(\.code), ["1234", "1234"])
    }

    func testTwoColumnAddressUsesDetailedValueOnlyWithGeometry() throws {
        let lines = [
            RecognizedTextLine(text: "地址", confidence: 0.95, minX: 0.1, midY: 0.8, width: 0.1, height: 0.03),
            RecognizedTextLine(text: "长兴路北段店", confidence: 0.95, minX: 0.38, midY: 0.8, width: 0.3, height: 0.03),
            RecognizedTextLine(text: "长兴路北段老李超市旁边", confidence: 0.95, minX: 0.38, midY: 0.755, width: 0.4, height: 0.03),
            RecognizedTextLine(text: "取件码", confidence: 0.95, minX: 0.1, midY: 0.70, width: 0.1, height: 0.03),
            RecognizedTextLine(text: "3-7-4162", confidence: 0.95, minX: 0.1, midY: 0.66, width: 0.32, height: 0.04),
        ]
        XCTAssertEqual(try imageExtractor.candidates(from: lines).first?.location, "长兴路北段老李超市旁边")
        XCTAssertNil(try parser.parse(lines.map(\.text).joined(separator: "\n")).location)
    }

    func testConflictingLocationsStayMissingAndStationNameDoesNotInferCourier() throws {
        let result = try parser.parse("已到北门驿站，已到南门便利店，取件码1234")
        XCTAssertNil(result.location)
        XCTAssertNil(PickupDirectory.roles(in: "东门邮政综合服务站\n取件码1234").courier)
        XCTAssertNil(PickupDirectory.roles(in: "【圆通妈妈驿站】取件码1234").courier)
    }

    func testCandidateIdentityCannotCollideAtSeparators() {
        XCTAssertNotEqual(PickupIdentity.key(code: "1234", location: "A|B", platform: "C"),
                          PickupIdentity.key(code: "1234", location: "A", platform: "B|C"))
    }

    func testImplicitPickupRequiresParcelContextAndExcludesRewards() throws {
        for text in ["活动奖励已到账，请点击领取 1234 积分。", "请凭1234领取优惠券", "快递会员活动，领取 1234 元红包"] {
            XCTAssertThrowsError(try parser.parseAll(text), text)
            XCTAssertThrowsError(try parser.parseAll(text, requiresLabel: true), text)
            XCTAssertThrowsError(try PickupSharedTextParser().candidates(from: text), text)
            XCTAssertThrowsError(try imageExtractor.candidates(from: [imageLine(text)]), text)
        }
        XCTAssertEqual(try parser.parse("请到北门驿站领取 7-3-0912").code, "7-3-0912")
        XCTAssertEqual(try parser.parse("请凭A1234到绿色果园取件").code, "A1234")
    }

    func testMaskedNotificationBoundaryDoesNotDependOnSuccessfulCode() throws {
        let text = "北门驿站\n取件码****\n取件码829146"
        for automatic in [true, false] {
            let parsed = try parser.parseAll(text, requiresLabel: automatic)
            XCTAssertEqual(parsed.map(\.code), ["829146"])
            XCTAssertNil(parsed.first?.location)
            XCTAssertEqual(parsed.first?.unresolvedNotificationCount, 1)
        }
        let shared = try PickupSharedTextParser().candidates(from: text)
        let images = try imageExtractor.candidates(from: text.components(separatedBy: .newlines).map { imageLine($0) })
        XCTAssertNil(shared.first?.location)
        XCTAssertNil(images.first?.location)
        XCTAssertEqual(images.first?.unresolvedNotificationCount, 1)
        XCTAssertTrue(images.first?.shouldSelectByDefault ?? false)
    }

    func testObsoleteAndReplacedCodesDoNotBecomeMultipleParcels() throws {
        for text in [
            "原取件码1234已失效，新取件码5678，请到南门便利店领取。",
            "旧取件码1234，新取件码5678，请到南门便利店领取。",
            "取件码1234更正为5678，请到南门便利店领取。",
            "取件码由1234改为5678，请到南门便利店领取。",
            "取件码1234已作废，请凭5678到南门便利店取件。",
        ] {
            XCTAssertEqual(try parser.parseAll(text, requiresLabel: true).map(\.code), ["5678"], text)
            XCTAssertEqual(try parser.parse(text).location, "南门便利店", text)
            XCTAssertEqual(try PickupSharedTextParser().candidates(from: text).map(\.code), ["5678"], text)
            XCTAssertEqual(try imageExtractor.candidates(from: [imageLine(text)]).map(\.code), ["5678"], text)
        }
    }

    func testAlternativesAreReviewOnlyAndCannotAutofillTwoParcels() throws {
        for separator in ["或", "或者取件码", "/取件码"] {
            let text = "取件码1234" + separator + "5678，请到北门驿站取件"
            XCTAssertThrowsError(try parser.parseAll(text)) { error in
                XCTAssertEqual(error as? PickupImportError, .ambiguousCode)
            }
            let candidates = try PickupSharedTextParser().candidates(from: text)
            XCTAssertEqual(candidates.map(\.code), ["1234", "5678"])
            XCTAssertTrue(candidates.allSatisfy { $0.reviewIssue == .alternatives && !$0.shouldSelectByDefault })
            XCTAssertTrue(candidates.allSatisfy { $0.location == "北门驿站" })
            XCTAssertEqual(Set(candidates.compactMap(\.alternativeGroup)).count, 1)
        }
        XCTAssertEqual(try parser.parseAll("取件码1234、5678，请到北门驿站取件").map(\.code), ["1234", "5678"])
    }

    func testPartialAlternativesDoNotPreventIndependentValidNotification() throws {
        let text = "【中通】已到北门驿站，取件码1111\n【丰巢】取件码1234或5678，已到南门快递柜"
        let parsed = try parser.parseAll(text, requiresLabel: true)
        XCTAssertEqual(parsed.map(\.code), ["1111"])
        XCTAssertEqual(parsed.first?.unresolvedNotificationCount, 1)
        let candidates = try PickupSharedTextParser().candidates(from: text)
        let review = PickupCandidateReview(candidates: candidates)
        XCTAssertEqual(try review.validatedSelection().map { $0.candidate.code }, ["1111"])
    }

    func testEllipsisAndBulletTruncationRequireCorrection() throws {
        for mark in ["…", "...", "••"] {
            let text = "【丰巢】取件码8291\(mark)，已到北门丰巢柜"
            XCTAssertThrowsError(try parser.parseAll(text, requiresLabel: true)) { error in
                XCTAssertEqual(error as? PickupImportError, .ambiguousCode)
            }
            let candidate = try XCTUnwrap(imageExtractor.candidates(from: [imageLine(text)]).first)
            XCTAssertEqual(candidate.reviewIssue, .truncated)
            XCTAssertFalse(candidate.shouldSelectByDefault)
            var review = PickupCandidateReview(candidates: [candidate])
            let id = try XCTUnwrap(review.items.first?.id)
            review.setSelected(true, id: id)
            XCTAssertEqual(review.selectedCount, 0)
            try review.update(id: id, code: "829146", location: "北门丰巢柜")
            XCTAssertEqual(try review.validatedSelection().first?.candidate.code, "829146")
        }
    }

    func testAmbiguousPlaceBetweenTwoCodeRowsStaysUnknown() throws {
        let text = "取件码1234\n北门驿站\n取件码5678"
        let parsed = try parser.parseAll(text)
        XCTAssertEqual(parsed.map(\.location), [nil, nil])
        XCTAssertTrue(parsed.last?.locationRequiresConfirmation ?? false)
        let candidates = try PickupSharedTextParser().candidates(from: text)
        XCTAssertFalse(candidates.last?.shouldSelectByDefault ?? true)
    }

    func testChoiceAndCorrectionDoNotExtractUnrelatedURLOrAddressValues() throws {
        XCTAssertThrowsError(try parser.parse("取件码请到 https://example.invalid/829146 查看"))
        XCTAssertEqual(try parser.parseAll("取件码1234，帮助网址 https://example.invalid/829146").map(\.code), ["1234"])
        XCTAssertEqual(try parser.parseAll("取件码1234，地址更正为5678号楼").map(\.code), ["1234"])
    }

    func testObsoleteReferenceIsNotCountedAsAnUnrecognizedNewNotification() throws {
        let result = try parser.parseAll("旧取件码1234\n新取件码5678")
        XCTAssertEqual(result.map(\.code), ["5678"])
        XCTAssertEqual(result.first?.unresolvedNotificationCount, 0)
    }

    // Geometry from the user-reported screenshot; personal names, addresses and numbers replaced.
    private func logisticsCardFixture() -> [RecognizedTextLine] {
        [
            RecognizedTextLine(text: "示例地图小区", confidence: 0.5, minX: 0.6100628942583075, midY: 0.9513081396166425, width: 0.1509433940305548, height: 0.013081395383545247),
            RecognizedTextLine(text: "m 圆通快递 YT0000000000001", confidence: 0.5, minX: 0.05974843179146191, midY: 0.5704873620166673, width: 0.459119479939089, height: 0.018908996164145875),
            RecognizedTextLine(text: "复制", confidence: 1, minX: 0.5628930808718201, midY: 0.5705692487642414, width: 0.06603773731296347, height: 0.01613849765258224),
            RecognizedTextLine(text: "物流电话", confidence: 1, minX: 0.8144317337478257, midY: 0.569767441882697, width: 0.13528747558593746, height: 0.017553199624791294),
            RecognizedTextLine(text: "● 待取件昨天 11:03", confidence: 0.30000001192092896, minX: 0.06289308812418504, midY: 0.5348530134569323, width: 0.3427672822596663, height: 0.020410251915921163),
            RecognizedTextLine(text: "您今天有2个包裹待取件＞", confidence: 0.5, minX: 0.5660377345532296, midY: 0.5341262692601192, width: 0.3805031469312766, height: 0.018956764203282073),
            RecognizedTextLine(text: "示例市实验花园北区4号楼店", confidence: 1, minX: 0.1477987400183374, midY: 0.48909883721586317, width: 0.5094339661679026, height: 0.01889534921899838),
            RecognizedTextLine(text: "实验花园北区新4号楼2单元106", confidence: 1, minX: 0.1477987414661635, midY: 0.4556185628754677, width: 0.3773584915419756, height: 0.016088455868812024),
            RecognizedTextLine(text: "取件码：5-5-1234", confidence: 1, minX: 0.14465409780969352, midY: 0.40270953931008274, width: 0.45283016916048735, height: 0.02634931095702353),
            RecognizedTextLine(text: "复制", confidence: 1, minX: 0.6352201242660062, midY: 0.40261627912427317, width: 0.06918239270226423, height: 0.017441860013911126),
            RecognizedTextLine(text: "联系驿站", confidence: 1, minX: 0.7515723299365984, midY: 0.35895931165361933, width: 0.1415094278626523, height: 0.017605633802816878),
            RecognizedTextLine(text: "您的快件已到达【兔喜生活】（示例市实验花园北区4号", confidence: 0.5, minX: 0.11635219101530585, midY: 0.31241015201793476, width: 0.7987421585341632, height: 0.017621555985046333),
            RecognizedTextLine(text: "楼店）实验花园北区新4号楼2单元106，请及时取件，如…展开", confidence: 0.5, minX: 0.11635219166656253, midY: 0.2906942623132593, width: 0.7955975031448622, height: 0.0203556611504353),
            RecognizedTextLine(text: "查看更多物流信息～", confidence: 0.30000001192092896, minX: 0.11635220392323106, midY: 0.25723787199790343, width: 0.2987421326718088, height: 0.017605633802816878),
            RecognizedTextLine(text: "收 实验花园北区3号楼（新）1单元1503", confidence: 0.5, minX: 0.06583652010827026, midY: 0.2055607101772977, width: 0.6576726881124205, height: 0.02226143599675856),
            RecognizedTextLine(text: "收件人 137******42 号码保护中", confidence: 0.30000001192092896, minX: 0.11635220796922838, midY: 0.17814331083188994, width: 0.7138364630230403, height: 0.0161703427632649),
            RecognizedTextLine(text: "某某图书旗舰店", confidence: 0.30000001192092896, minX: 0.11635220229531065, midY: 0.11700581396398568, width: 0.49371068922139827, height: 0.01889534921899827),
        ]
    }

    func testLogisticsCardRecognizesLogoPrefixedCourierAndUnlabelledShop() throws {
        let results = try imageExtractor.candidates(from: logisticsCardFixture())
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.code, "5-5-1234")
        XCTAssertEqual(results.first?.platform, "圆通")
        XCTAssertEqual(results.first?.location, "示例市实验花园北区4号楼店")
        XCTAssertFalse(results.first!.locationRequiresConfirmation)
    }

    func testShopTitleNeedsAlignedDetailAndGeometry() throws {
        let fixture = logisticsCardFixture()
        let withoutGeometry = fixture.map { imageLine($0.text) }
        XCTAssertNil(try imageExtractor.candidates(from: withoutGeometry).first?.location)
        let withoutDetail = fixture.filter { $0.text != "实验花园北区新4号楼2单元106" }
        XCTAssertNil(try imageExtractor.candidates(from: withoutDetail).first?.location)
        let misaligned = fixture.map { row in
            row.text == "示例市实验花园北区4号楼店"
                ? RecognizedTextLine(text: row.text, confidence: row.confidence, minX: 0.7,
                    midY: row.midY, width: row.width, height: row.height) : row
        }
        XCTAssertNil(try imageExtractor.candidates(from: misaligned).first?.location)
    }

    func testLogisticsCardsKeepCouriersAndShopsIndependent() throws {
        func row(_ text: String, _ y: Double) -> RecognizedTextLine {
            RecognizedTextLine(text: text, confidence: 0.95, minX: 0.15, midY: y, width: 0.55, height: 0.02)
        }
        let results = try imageExtractor.candidates(from: [
            row("m 圆通快递 YT0000000000001", 0.9),
            row("示例花园北区4号楼店", 0.86), row("北区4号楼2单元106", 0.82), row("取件码1234", 0.78),
            row("中通快递 0000000000002", 0.74),
            row("示例花园南区5号楼店", 0.70), row("南区5号楼1单元102", 0.66), row("取件码5678", 0.62),
        ])
        XCTAssertEqual(results.map(\.code), ["1234", "5678"])
        XCTAssertEqual(results.map(\.platform), ["圆通", "中通"])
        XCTAssertEqual(results.map(\.location), ["示例花园北区4号楼店", "示例花园南区5号楼店"])
    }

    func testCourierLogoCleanupRequiresLiteralCourierAndTrackingRow() throws {
        for text in ["YT0000000000001", "m 圆通快递旗舰店", "圆通快递客服 0000000000001"] {
            let results = try imageExtractor.candidates(from: [imageLine(text), imageLine("取件码1234")])
            XCTAssertNil(results.first?.platform, text)
        }
    }

    func testServiceSMSShopAndDetailedAddressAreOneLocationAcrossEntrances() throws {
        let text = "【兔喜生活】您有包裹已到达示例花园北区4号楼店，取件码为111-111-111，地址:花园北区新4号楼2单元106"
        for requiresLabel in [false, true] {
            let result = try parser.parseAll(text, requiresLabel: requiresLabel).first!
            XCTAssertEqual(result.code, "111-111-111")
            XCTAssertEqual(result.location, "示例花园北区4号楼店")
            XCTAssertFalse(result.locationRequiresConfirmation)
        }
        for candidate in [try PickupSharedTextParser().candidates(from: text).first!,
                          try imageExtractor.candidates(from: [imageLine(text)]).first!] {
            XCTAssertEqual(candidate.location, "示例花园北区4号楼店")
            XCTAssertFalse(candidate.locationRequiresConfirmation)
            XCTAssertEqual(PickupDirectory.displayLabel(for: candidate.platform!), "取件服务 · 兔喜")
        }
        XCTAssertNil(PickupDirectory.roles(in: text).courier)
        XCTAssertEqual(PickupDirectory.roles(in: text).service, "兔喜")
    }

    func testUnrelatedOrConflictingAddressMustNotBeSilentlyMerged() throws {
        for detail in ["花园北区新5号楼2单元106", "其他小区4号楼2单元106", "花园北区4号楼南门驿站"] {
            let result = try parser.parse("已到示例花园北区4号楼店，取件码1234，地址：" + detail)
            XCTAssertNil(result.location, detail)
            XCTAssertTrue(result.locationRequiresConfirmation, detail)
        }
        let result = try parser.parse("已到北门驿站，取件码1234，收货地址：家园4号楼101")
        XCTAssertEqual(result.location, "北门驿站")
        XCTAssertFalse(result.locationRequiresConfirmation)
    }

    func testServiceBrandLabelsNeverAssertCourierOwnership() {
        for entry in PickupDirectory.services {
            for alias in entry.aliases {
                XCTAssertEqual(PickupDirectory.displayLabel(for: alias), "取件服务 · " + entry.name)
                XCTAssertNil(PickupDirectory.roles(in: "【" + alias + "】取件码1234").courier)
            }
        }
        XCTAssertEqual(PickupDirectory.displayLabel(for: "圆通"), "圆通")
        XCTAssertEqual(PickupDirectory.roles(in: "【兔喜生活】您的圆通包裹已到北门驿站").courier, "圆通")
    }

    private func imageLine(
        _ text: String,
        confidence: Float = 0.92
    ) -> RecognizedTextLine {
        RecognizedTextLine(
            text: text,
            confidence: confidence,
            minX: 0,
            midY: 0
        )
    }
}
