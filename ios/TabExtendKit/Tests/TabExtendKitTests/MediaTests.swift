import Foundation
import Security
import Testing

@testable import TabExtendKit

@Suite struct GeometryTests {
    @Test func theStreamKeepsTheScreensShape() {
        #expect(StreamSize.forDisplay(width: 2752, height: 2064, fps: 60) == (2752, 2064))
        #expect(StreamSize.forDisplay(width: 2361, height: 1641, fps: 60) == (2360, 1640))  // even
    }

    @Test func largeScreensShrinkToWhatH264Allows() {
        let (w, h) = StreamSize.forDisplay(width: 6016, height: 3384, fps: 60)
        #expect(w <= 4096 && w % 2 == 0 && h % 2 == 0)
        #expect(abs(Double(h) / Double(w) - 3384.0 / 6016) < 0.01)
        #expect(((w + 15) / 16) * ((h + 15) / 16) * 60 <= 2_073_600)
    }

    @Test func thePictureIsFittedWithBars() {
        #expect(contentRect(video: CGSize(width: 1600, height: 1200), view: CGSize(width: 800, height: 600))
            == CGRect(x: 0, y: 0, width: 800, height: 600))
        #expect(contentRect(video: CGSize(width: 100, height: 100), view: CGSize(width: 400, height: 200))
            == CGRect(x: 100, y: 0, width: 200, height: 200))
        #expect(contentRect(video: .zero, view: CGSize(width: 4, height: 2)) == CGRect(x: 0, y: 0, width: 4, height: 2))
    }
}

@Suite struct H264Tests {
    let stream = Data([0, 0, 0, 1, 0x67, 1, 2, 0, 0, 1, 0x68, 3, 0, 0, 0, 1, 0x65, 4, 0, 0, 1, 0x41, 5])

    @Test func splitsAnnexBAtBothStartCodeLengths() {
        #expect(H264.nalUnits(stream) == [Data([0x67, 1, 2]), Data([0x68, 3]), Data([0x65, 4]), Data([0x41, 5])])
        #expect(H264.nalUnits(Data([1, 2, 3])) == [])
        #expect(H264.nalUnits(Data()) == [])
        #expect(H264.nalUnits(Data([0, 0, 1])) == [])
    }

    @Test func separatesParameterSetsFromThePicture() {
        let unit = H264.accessUnit(stream)
        #expect(unit.sps == Data([0x67, 1, 2]))
        #expect(unit.pps == Data([0x68, 3]))
        #expect(unit.avcc == Data([0, 0, 0, 2, 0x65, 4, 0, 0, 0, 2, 0x41, 5]))  // length-prefixed
    }
}

@Suite struct AudioTests {
    @Test func convertsSigned16BitStereoToFloats() {
        let (left, right) = PCM.deinterleave(Data([0, 0x80, 0xff, 0x7f, 0, 0x40, 0, 0, 9]))  // odd byte ignored
        #expect(left == [-1, 0.5])
        #expect(right == [32767.0 / 32768, 0])
    }

    @Test func dropsSoundRatherThanLetItLag() {
        var budget = AudioBudget(limit: 100)
        var answers = [budget.accept(60), budget.accept(60), budget.accept(40)]
        budget.played(60)
        answers.append(budget.accept(60))
        #expect(answers == [true, false, true, true])
    }
}

@Suite struct CertificateTests {
    @Test func theSelfSignedCertificateIsOneAppleAccepts() throws {
        var error: Unmanaged<CFError>?
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256]
        let key = try #require(SecKeyCreateRandomKey(attributes as CFDictionary, &error))  // in memory only
        let der = try Certificate.selfSigned(commonName: "TabExtend iPad", key: key)
        let certificate = try #require(SecCertificateCreateWithData(nil, der as CFData))
        #expect(SecCertificateCopySubjectSummary(certificate) as String? == "TabExtend iPad")

        // Its signature verifies with its own key.
        var trust: SecTrust?
        SecTrustCreateWithCertificates(certificate, SecPolicyCreateBasicX509(), &trust)
        let built = try #require(trust)
        SecTrustSetAnchorCertificates(built, [certificate] as CFArray)
        var why: CFError?
        #expect(SecTrustEvaluateWithError(built, &why), "\(String(describing: why))")
    }

    @Test func derLengthsUseTheLongForm() {
        #expect(DER.encode(0x04, Data(count: 5)).prefix(2) == Data([0x04, 5]))
        #expect(DER.encode(0x04, Data(count: 200)).prefix(3) == Data([0x04, 0x81, 200]))
        #expect(DER.encode(0x04, Data(count: 300)).prefix(4) == Data([0x04, 0x82, 1, 44]))
    }
}
