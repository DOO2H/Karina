#!/usr/bin/env python3
"""Remove the shake-to-open path from CustomRPC.m during the dylib build.

The three-finger double-tap gesture remains intact. Fail the build if the
expected source patterns are not found so upstream changes are not silently
mis-patched.
"""
from pathlib import Path
import re

source = Path("CustomRPC.m")
text = source.read_text(encoding="utf-8")

swizzle = "        crpc_swizzle([UIWindow class], @selector(motionEnded:withEvent:), @selector(crpc_motionEnded:withEvent:));\n"
if text.count(swizzle) != 1:
    raise SystemExit("Expected exactly one UIWindow shake swizzle; refusing to patch")
text = text.replace(swizzle, "", 1)

shake_category = re.compile(
    r"@interface UIWindow \\(CustomRPCShake\\)\s*"
    r"- \(void\)crpc_motionEnded:.*?@end\s*"
    r"@implementation UIWindow \\(CustomRPCShake\\).*?@end\s*",
    re.DOTALL,
)
text, category_count = shake_category.subn("", text, count=1)
if category_count != 1:
    raise SystemExit("Expected UIWindow shake category; refusing to patch")

items = 'initWithItems:@[@"3-Finger Double Tap", @"Shake iPhone"]'
if text.count(items) != 1:
    raise SystemExit("Expected trigger selector containing shake option; refusing to patch")
text = text.replace(items, 'initWithItems:@[@"3-Finger Double Tap"]', 1)

selection = 'self.triggerControl.selectedSegmentIndex = ([ud integerForKey:kRPCTriggerMode] == 1) ? 1 : 0;'
if text.count(selection) != 1:
    raise SystemExit("Expected trigger selector initialization; refusing to patch")
text = text.replace(selection, 'self.triggerControl.selectedSegmentIndex = 0;', 1)

save_selection = '[ud setInteger:self.triggerControl.selectedSegmentIndex forKey:kRPCTriggerMode];'
if text.count(save_selection) != 1:
    raise SystemExit("Expected trigger selector persistence; refusing to patch")
text = text.replace(save_selection, '[ud setInteger:0 forKey:kRPCTriggerMode];', 1)

text = text.replace(
    "#pragma mark - Safe Runtime Hooks, Shake Trigger & Window Presentation",
    "#pragma mark - Safe Runtime Hooks, Three-Finger Trigger & Window Presentation",
    1,
)
source.write_text(text, encoding="utf-8")
print("Removed shake-to-open; kept the three-finger double-tap trigger.")
