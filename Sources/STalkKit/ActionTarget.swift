import AppKit
import ObjectiveC
import STalkCore

/// Target object that runs a Smalltalk block as a control's action. Retained by the control
/// through an associated object, so `button onAction: [...]` needs no extra bookkeeping.
final class STActionTarget: NSObject {
    static var key: UInt8 = 0
    let block: STBlock

    init(_ block: STBlock) { self.block = block }

    @objc func fire(_ sender: Any?) {
        block.callFromHost([sender as AnyObject?])
    }

    /// Installs (or removes, for nil) a block action. Returns false if the value is not a block.
    static func attach(_ value: AnyObject?, to control: NSObject, setTarget: (AnyObject?, Selector?) -> Void) -> Bool {
        guard let v = value else {
            objc_setAssociatedObject(control, &key, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            setTarget(nil, nil)
            return true
        }
        guard let b = v as? STBlock else { return false }
        let t = STActionTarget(b)
        objc_setAssociatedObject(control, &key, t, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        setTarget(t, #selector(fire(_:)))
        return true
    }
}

// From Smalltalk: `button onAction: [:sender | ...]` (sender is optional). nil removes the action.
extension NSControl {
    @objc(onAction:) public func st_onAction(_ block: AnyObject?) {
        if !STActionTarget.attach(block, to: self, setTarget: { self.target = $0; self.action = $1 }) {
            NSException(name: .invalidArgumentException, reason: "onAction: expects a block", userInfo: nil).raise()
        }
    }
}

extension NSMenuItem {
    @objc(onAction:) public func st_onAction(_ block: AnyObject?) {
        if !STActionTarget.attach(block, to: self, setTarget: { self.target = $0; self.action = $1 }) {
            NSException(name: .invalidArgumentException, reason: "onAction: expects a block", userInfo: nil).raise()
        }
    }
}
