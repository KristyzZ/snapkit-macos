import Foundation

enum WorkflowStep:String,Equatable {case beautify,history,copyImage,copyText,save,transfer}
enum WorkflowEngine {
    static func plan(_ workflow:Workflow?,preferences:Preferences,capture:CaptureKind) throws -> [WorkflowStep] {
        if let error = workflow?.validation {throw SnapError(message:error)}
        var steps:[WorkflowStep] = []
        if workflow?.beautify == true {steps.append(.beautify)}
        if preferences.history {steps.append(.history)}
        steps.append(capture == .text || workflow?.ocr == true ? .copyText : .copyImage)
        if workflow?.save ?? preferences.save {steps.append(.save)}
        if workflow?.app != nil && workflow?.app != "None" {steps.append(.transfer)}
        return steps
    }
}
