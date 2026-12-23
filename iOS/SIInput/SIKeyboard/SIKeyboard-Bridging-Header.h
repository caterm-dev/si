#import <UIKit/UIKit.h>

// UIKit declares the identifier nonnull, but the proxy can return nil while
// attaching or detaching. Check nullability before Swift bridges NSUUID to UUID.
static inline NSUUID * _Nullable SIKeyboardDocumentID(UIInputViewController * _Nonnull controller) {
    return controller.textDocumentProxy.documentIdentifier;
}
