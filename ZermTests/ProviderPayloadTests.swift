import Foundation
import Testing

@testable import Zerm

struct ProviderPayloadTests {
    @Test func uploadAndPollingResponsesPreserveProviderKeys() throws {
        let audioURL = "https://example.com/audio"
        let upload = try CloudHTTP.decode(
            AssemblyAIProvider.UploadResponse.self,
            from: Data(#"{"upload_url":"https://example.com/audio"}"#.utf8))
        #expect(upload.uploadURL == audioURL)
        let file = try CloudHTTP.decode(
            GladiaProvider.Uploaded.self,
            from: Data(#"{"audio_url":"https://example.com/audio"}"#.utf8))
        #expect(file.audioURL == audioURL)
        let job = try CloudHTTP.decode(
            GladiaProvider.Job.self,
            from: Data(#"{"status":"done","result":{"transcription":{"full_transcript":"שלום"}}}"#.utf8))
        #expect(job.result?.transcription?.fullTranscript == "שלום")
        let status = try CloudHTTP.decode(
            SonioxProvider.Status.self,
            from: Data(#"{"status":"error","error_message":"fixture failure"}"#.utf8))
        #expect(status.errorMessage == "fixture failure")
        #expect(throws: (any Error).self) {
            try CloudHTTP.decode(AssemblyAIProvider.UploadResponse.self, from: Data("{}".utf8))
        }
    }

    @Test func licensePayloadsPreserveOrganizationAndActivationLimits() throws {
        let request = PolarService.ActivationRequest(key: "fixture", organizationID: "sample", label: "test", meta: [:])
        let data = try JSONEncoder().encode(request)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["organization_id"] as? String == "sample")
        #expect(body["organizationID"] == nil)
        let decoder = JSONDecoder()
        let info = try decoder.decode(
            PolarService.LicenseValidationResponse.self,
            from: Data(#"{"status":"active","limit_activations":2}"#.utf8))
        #expect(info.limitActivations == 2)
        let result = try decoder.decode(
            PolarService.ActivationResult.self,
            from: Data(#"{"id":"test","license_key":{"status":"active","limit_activations":3}}"#.utf8))
        #expect(result.licenseKey.limitActivations == 3)
    }
}
