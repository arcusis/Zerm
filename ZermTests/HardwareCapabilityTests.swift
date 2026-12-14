import Foundation
import Testing

@testable import Zerm

struct HardwareCapabilityTests {

    @Test func metalTensorPathRequiresApple10AndAvailableOS() {
        #expect(
            HardwareCapability.metalTensorDecision(
                supportsApple10: true,
                isAvailable: true,
                explicitlyDisabled: false
            ) == HardwareCapability.MetalTensorDecision(enabled: true, reason: "Apple10 GPU"))
        #expect(
            HardwareCapability.metalTensorDecision(
                supportsApple10: false,
                isAvailable: true,
                explicitlyDisabled: false
            ) == HardwareCapability.MetalTensorDecision(enabled: false, reason: "GPU does not support Apple10"))
        #expect(
            HardwareCapability.metalTensorDecision(
                supportsApple10: true,
                isAvailable: false,
                explicitlyDisabled: false
            ) == HardwareCapability.MetalTensorDecision(enabled: false, reason: "requires macOS 26"))
    }

    @Test func metalTensorPathRespectsExplicitDisable() {
        #expect(
            HardwareCapability.metalTensorDecision(
                supportsApple10: true,
                isAvailable: true,
                explicitlyDisabled: true
            ) == HardwareCapability.MetalTensorDecision(enabled: false, reason: "explicitly disabled"))
    }

    @Test func nonApple10GPUClearsInheritedTensorOverride() {
        guard !HardwareCapability.supportsApple10GPU else { return }
        setenv("GGML_METAL_TENSOR_ENABLE", "1", 1)

        let decision = HardwareCapability.configureMetalTensorPath()

        #expect(!decision.enabled)
        #expect(getenv("GGML_METAL_TENSOR_ENABLE") == nil)
    }

    @Test func smallModelFitsOn8GB() {
        let fit = HardwareCapability.fit(forEstimatedRAMGB: 1.5, physicalMemoryGB: 8)
        guard case .good = fit else {
            Issue.record("Expected .good, got \(fit)")
            return
        }
    }

    @Test func midModelWarnsOn8GB() {
        // Gemma 4 E2B (~4 GB peak) should warn but stay installable on 8 GB.
        let fit = HardwareCapability.fit(forEstimatedRAMGB: 4.0, physicalMemoryGB: 8)
        guard case .heavy = fit else {
            Issue.record("Expected .heavy, got \(fit)")
            return
        }
        #expect(!fit.blocksInstall)
    }

    @Test func largeModelBlockedOn8GB() {
        // Gemma 4 12B (~9 GB peak) must be blocked on 8 GB.
        let fit = HardwareCapability.fit(forEstimatedRAMGB: 9.0, physicalMemoryGB: 8)
        #expect(fit.blocksInstall)
    }

    @Test func largeModelWarnsOn16GB() {
        let fit = HardwareCapability.fit(forEstimatedRAMGB: 9.0, physicalMemoryGB: 16)
        guard case .heavy = fit else {
            Issue.record("Expected .heavy, got \(fit)")
            return
        }
    }

    @Test func hugeModelBlockedOn16GBButAllowedOn32GB() {
        // Gemma 3 27B (~19 GB peak).
        #expect(HardwareCapability.fit(forEstimatedRAMGB: 19.0, physicalMemoryGB: 16).blocksInstall)
        #expect(!HardwareCapability.fit(forEstimatedRAMGB: 19.0, physicalMemoryGB: 32).blocksInstall)
    }

    @MainActor
    @Test func everyLLMPackageHasARAMEstimate() {
        for package in LocalLLMModelManager.packages {
            #expect(package.estimatedRAMGB > 0)
        }
    }

    @Test func inferenceThreadCountIsSane() {
        let threads = HardwareCapability.inferenceThreadCount
        #expect(threads >= 1)
        #expect(threads <= 8)
        #expect(HardwareCapability.performanceCoreCount >= 1)
    }

    @Test @MainActor func enhancementDefaultIsGemma4E2B() {
        #expect(HardwareCapability.recommendedEnhancementLocalLLMFileName == "gemma-4-E2B_q4_0-it.gguf")
        #expect(LocalLLMModelManager.enhancementDefaultPackage.fileName == "gemma-4-E2B_q4_0-it.gguf")
        #expect(LocalLLMModelManager.enhancementDefaultPackage.jobs.contains(.enhancement))
    }

    /// The retired models must not come back by accident: each was disqualified on measurement,
    /// not on taste. See `RetiredLocalLLMMigration` for the per-model numbers.
    @Test @MainActor func retiredModelsAreOffTheCatalogEntirely() {
        for retired in RetiredLocalLLMMigration.retiredFileNames {
            #expect(!LocalLLMModelManager.packages.contains(where: { $0.fileName == retired }), "\(retired)")
        }
    }

    @Test @MainActor func bothJobsResolveToAModelThatIsActuallyInTheCatalog() {
        for role in [LocalLLMRole.enhancement, .reading] {
            let package = LocalLLMModelManager.package(for: role)
            #expect(LocalLLMModelManager.packages.contains(where: { $0.fileName == package.fileName }))
            #expect(package.jobs.contains(role), "\(package.fileName) does not serve \(role.rawValue)")
        }
    }

    @Test func localLLMRecommendationKeepsAppleSiliconOnTheEfficientDefault() {
        #expect(
            HardwareCapability.recommendedLocalLLMFileName(
                physicalMemoryGB: 8,
                isAppleSilicon: true
            ) == "gemma-4-E2B_q4_0-it.gguf")
        #expect(
            HardwareCapability.recommendedLocalLLMFileName(
                physicalMemoryGB: 16,
                isAppleSilicon: true
            ) == "gemma-4-E2B_q4_0-it.gguf")
        #expect(
            HardwareCapability.recommendedLocalLLMFileName(
                physicalMemoryGB: 64,
                isAppleSilicon: true
            ) == "gemma-4-E2B_q4_0-it.gguf")
        #expect(
            HardwareCapability.recommendedLocalLLMFileName(
                physicalMemoryGB: 64,
                isAppleSilicon: false
            ) == "gemma-3-1b-it-Q4_K_M.gguf")
    }

    @Test func localLLMContextLeavesRoomForOtherOnDeviceModels() {
        #expect(HardwareCapability.localLLMContextSize(physicalMemoryGB: 8) == 4_096)
        #expect(HardwareCapability.localLLMContextSize(physicalMemoryGB: 16) == 8_192)
        #expect(HardwareCapability.localLLMContextSize(physicalMemoryGB: 32) == 8_192)
        #expect(HardwareCapability.localLLMContextSize(physicalMemoryGB: 64) == 8_192)
    }
}
