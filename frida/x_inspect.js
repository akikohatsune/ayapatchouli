// Frida runtime inspector for X / Twitter iOS (XAdBlocker, XSpeedBoost, XMediaMenu)
// Usage: frida -U -n X -l frida/x_inspect.js

if (ObjC.available) {
    console.log("[XInspect] Attached to X iOS");

    // 1. Find real Timeline / Promoted / Scribe / MediaViewer classes loaded in this build
    const keywords = [
        "Promoted", "DynamicVideoAd", "ItemsDataViewController",
        "URTViewController", "Scribe", "LivePipeline",
        "Slideshow", "Immersive"
    ];
    for (const kw of keywords) {
        const matches = Object.keys(ObjC.classes).filter(c => c.includes(kw));
        console.log(`[Classes:${kw}] (${matches.length}) =>`, matches.slice(0, 12).join(", "));
    }

    // 2. Trace AVPlayerItem URLs (helps verify MP4 vs HLS .m3u8 in XMediaMenu)
    if (ObjC.classes.AVPlayerItem) {
        const initWithAsset = ObjC.classes.AVPlayerItem["- initWithAsset:automaticallyLoadedAssetKeys:"];
        if (initWithAsset) {
            Interceptor.attach(initWithAsset.implementation, {
                onEnter(args) {
                    try {
                        const asset = new ObjC.Object(args[2]);
                        if (asset.respondsToSelector_(ObjC.selector("URL"))) {
                            console.log("[AVPlayerItem URL]", asset.URL().absoluteString().toString());
                        }
                    } catch (e) {}
                }
            });
            console.log("[XInspect] Hooked -[AVPlayerItem initWithAsset:automaticallyLoadedAssetKeys:]");
        }
    }

    // 3. Trace top presented UIViewController (helps verify XMediaMenu viewer class names)
    if (ObjC.classes.UIViewController) {
        const viewDidAppear = ObjC.classes.UIViewController["- viewDidAppear:"];
        if (viewDidAppear) {
            Interceptor.attach(viewDidAppear.implementation, {
                onEnter(args) {
                    try {
                        const vc = new ObjC.Object(args[0]);
                        const name = vc.$className;
                        if (/slide|media|video|photo|immersive|gallery|player/i.test(name)) {
                            console.log("[MediaVC viewDidAppear]", name);
                        }
                    } catch (e) {}
                }
            });
            console.log("[XInspect] Hooked -[UIViewController viewDidAppear:] for media VCs");
        }
    }

    console.log("[XInspect] Ready. Scroll timeline or open a video/photo to see live logs.");
} else {
    console.log("[XInspect] Objective-C runtime not available.");
}
