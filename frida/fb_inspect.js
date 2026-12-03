// Frida runtime inspector for Facebook iOS (FBAdBlocker)
// Usage: frida -U -n Facebook -l frida/fb_inspect.js

if (ObjC.available) {
    console.log("[FBInspect] Attached to Facebook iOS");

    // 1. Find real Ad / Sponsored / VideoAd / TextRenderer classes loaded in this build
    const keywords = [
        "Sponsored", "AdBreak", "InstreamAd", "CommercialBreak",
        "CKTextComponent", "FBRichText", "ASTextNode"
    ];
    for (const kw of keywords) {
        const matches = Object.keys(ObjC.classes).filter(c => c.includes(kw));
        console.log(`[Classes:${kw}] (${matches.length}) =>`, matches.slice(0, 12).join(", "));
    }

    // 2. Hook CKTextComponentLayer setRenderer: to log any Sponsored badge text live
    if (ObjC.classes.CKTextComponentLayer) {
        const setRenderer = ObjC.classes.CKTextComponentLayer["- setRenderer:"];
        if (setRenderer) {
            Interceptor.attach(setRenderer.implementation, {
                onEnter(args) {
                    try {
                        const renderer = new ObjC.Object(args[2]);
                        let text = null;
                        if (renderer.respondsToSelector_(ObjC.selector("attributedString"))) {
                            const attr = renderer.attributedString();
                            if (attr) text = attr.string().toString();
                        }
                        if (text && /sponsored|được tài trợ|quảng cáo/i.test(text)) {
                            console.log("[CKTextComponentLayer MATCH]", JSON.stringify(text));
                        }
                    } catch (e) {}
                }
            });
            console.log("[FBInspect] Hooked -[CKTextComponentLayer setRenderer:]");
        }
    }

    // 3. Helper callable from Frida REPL: dumpFeedCells()
    globalThis.dumpFeedCells = function () {
        ObjC.schedule(ObjC.mainQueue, () => {
            const cells = ObjC.chooseSync(ObjC.classes.UICollectionViewCell);
            console.log(`[dumpFeedCells] Total live cells: ${cells.length}`);
            cells.slice(0, 15).forEach((cell, idx) => {
                const cls = cell.$className;
                const h = cell.frame()[1][1];
                const a11y = cell.accessibilityLabel() ? cell.accessibilityLabel().toString() : "";
                console.log(`  #${idx} ${cls} h=${h.toFixed(1)} a11y=${JSON.stringify(a11y.slice(0, 80))}`);
            });
        });
    };

    console.log("[FBInspect] Ready. Type dumpFeedCells() in REPL while scrolling feed.");
} else {
    console.log("[FBInspect] Objective-C runtime not available.");
}
