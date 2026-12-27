#!/usr/bin/env python3
"""Writes ios/Gremlets.xcodeproj/project.pbxproj (an iOS app + its WidgetKit extension, and the Apple Watch app + its
complication, all using the GremletsCore library from the Swift package at the repo root). Re-run after adding or
removing source files:
    python3 ios/scripts/make-project.py
GREMLETS_WATCH=0 leaves the watch out (for a team with no Apple Watch registered).
"""
import hashlib, os
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))  # ios/
WATCH = os.environ.get("GREMLETS_WATCH", "1") != "0"

def uid(*parts):
    return hashlib.md5("/".join(parts).encode()).hexdigest()[:24].upper()

APP_ID = "com.braydonhart.gremlets.ios"
WIDGET_ID = APP_ID + ".widget"
SHARE_ID = APP_ID + ".share"
WATCH_ID = APP_ID + ".watchkitapp"
WATCH_WIDGET_ID = WATCH_ID + ".widget"
TEAM = "3X47URKK6N"  # Braydon Hart (the Apple Developer account); Xcode signs automatically with it

def swift_files(d):
    return sorted(f for f in os.listdir(os.path.join(ROOT, d)) if f.endswith(".swift"))

groups = {"GremletsApp": swift_files("GremletsApp"), "GremletsWidget": swift_files("GremletsWidget"), "Shared": swift_files("Shared"),
          "GremletsShare": swift_files("GremletsShare")}
if WATCH:
    groups.update({"GremletsWatch": swift_files("GremletsWatch"), "GremletsWatchWidget": swift_files("GremletsWatchWidget"),
                   "WatchShared": swift_files("WatchShared")})
objs = []
def obj(i, body): objs.append((i, body))

# File references
ref = {}
for g, files in groups.items():
    for f in files:
        ref[(g, f)] = uid("ref", g, f)
        obj(ref[(g, f)], f'{{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "{f}"; sourceTree = "<group>"; }}')
extra = {
    ("GremletsApp", "Info.plist"): "text.plist.xml", ("GremletsApp", "GremletsApp.entitlements"): "text.plist.entitlements",
    ("GremletsApp", "Assets.xcassets"): "folder.assetcatalog",
    ("GremletsWidget", "Info.plist"): "text.plist.xml", ("GremletsWidget", "GremletsWidget.entitlements"): "text.plist.entitlements",
    ("GremletsShare", "Info.plist"): "text.plist.xml", ("GremletsShare", "GremletsShare.entitlements"): "text.plist.entitlements",
    ("Shared", "Sprites"): "folder", ("Shared", "Art"): "folder",
}
# Privacy manifests (required by the App Store: the UserDefaults reasons).
for g in ("GremletsApp", "GremletsWidget", "GremletsShare") + (("GremletsWatch", "GremletsWatchWidget") if WATCH else ()):
    extra[(g, "PrivacyInfo.xcprivacy")] = "text.xml"
if WATCH:
    extra[("GremletsWatch", "Assets.xcassets")] = "folder.assetcatalog"
if WATCH:
    extra.update({("GremletsWatch", "Info.plist"): "text.plist.xml", ("GremletsWatch", "GremletsWatch.entitlements"): "text.plist.entitlements",
                  ("GremletsWatchWidget", "Info.plist"): "text.plist.xml",
                  ("GremletsWatchWidget", "GremletsWatchWidget.entitlements"): "text.plist.entitlements"})
for (g, f), t in extra.items():
    ref[(g, f)] = uid("ref", g, f)
    obj(ref[(g, f)], f'{{isa = PBXFileReference; lastKnownFileType = {t}; path = "{f}"; sourceTree = "<group>"; }}')
APP_PRODUCT, WIDGET_PRODUCT = uid("product", "app"), uid("product", "widget")
WATCH_PRODUCT, WATCH_WIDGET_PRODUCT = uid("product", "watch"), uid("product", "watchwidget")
obj(APP_PRODUCT, '{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = Gremlets.app; sourceTree = BUILT_PRODUCTS_DIR; }')
obj(WIDGET_PRODUCT, '{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = GremletsWidgetExtension.appex; sourceTree = BUILT_PRODUCTS_DIR; }')
SHARE_PRODUCT = uid("product", "share")
obj(SHARE_PRODUCT, '{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = GremletsShareExtension.appex; sourceTree = BUILT_PRODUCTS_DIR; }')
products = [APP_PRODUCT, WIDGET_PRODUCT, SHARE_PRODUCT]
if WATCH:
    obj(WATCH_PRODUCT, '{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = GremletsWatch.app; sourceTree = BUILT_PRODUCTS_DIR; }')
    obj(WATCH_WIDGET_PRODUCT, '{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = GremletsWatchWidgetExtension.appex; sourceTree = BUILT_PRODUCTS_DIR; }')
    products += [WATCH_PRODUCT, WATCH_WIDGET_PRODUCT]

# Groups
MAIN, PRODUCTS = uid("group", "main"), uid("group", "products")
gid = {g: uid("group", g) for g in groups}
for g in groups:
    kids = [ref[k] for k in ref if k[0] == g]
    obj(gid[g], '{isa = PBXGroup; children = (%s); path = %s; sourceTree = "<group>"; }' % (", ".join(kids), g))
obj(PRODUCTS, '{isa = PBXGroup; children = (%s); name = Products; sourceTree = "<group>"; }' % ", ".join(products))
obj(MAIN, '{isa = PBXGroup; children = (%s, %s); sourceTree = "<group>"; }' % (", ".join(gid.values()), PRODUCTS))

# Package
PKG = uid("pkg")
obj(PKG, '{isa = XCLocalSwiftPackageReference; relativePath = ..; }')
def core(name):
    i = uid("pkgdep", name)
    obj(i, '{isa = XCSwiftPackageProductDependency; package = %s; productName = GremletsCore; }' % PKG)
    return i

PROJECT = uid("project")

def target(name, src_groups, resources, product, product_type, pkgdep, info, ents, bundle_id, extra_settings,
           deps=(), extra_phases=(), extra_srcs=()):
    t = uid("target", name)
    bf = lambda *p: uid("bf", name, *p)
    srcs = []
    for g in src_groups:
        for f in groups[g]:
            obj(bf("src", g, f), '{isa = PBXBuildFile; fileRef = %s; }' % ref[(g, f)]); srcs.append(bf("src", g, f))
    for g, f in extra_srcs:
        obj(bf("src", g, f), '{isa = PBXBuildFile; fileRef = %s; }' % ref[(g, f)]); srcs.append(bf("src", g, f))
    res = []
    for k in resources:
        obj(bf("res", *k), '{isa = PBXBuildFile; fileRef = %s; }' % ref[k]); res.append(bf("res", *k))
    obj(bf("fw"), '{isa = PBXBuildFile; productRef = %s; }' % pkgdep)
    ps, pr, pf = uid("phase", name, "src"), uid("phase", name, "res"), uid("phase", name, "fw")
    obj(ps, '{isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (%s); runOnlyForDeploymentPostprocessing = 0; }' % ", ".join(srcs))
    obj(pr, '{isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = (%s); runOnlyForDeploymentPostprocessing = 0; }' % ", ".join(res))
    obj(pf, '{isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (%s); runOnlyForDeploymentPostprocessing = 0; }' % bf("fw"))
    common = {
        "CODE_SIGN_STYLE": "Automatic", "CODE_SIGN_ENTITLEMENTS": ents, "DEVELOPMENT_TEAM": f'"{TEAM}"',
        "INFOPLIST_FILE": info, "GENERATE_INFOPLIST_FILE": "YES", "IPHONEOS_DEPLOYMENT_TARGET": "26.0",
        "MARKETING_VERSION": "1.0", "CURRENT_PROJECT_VERSION": "7", "PRODUCT_BUNDLE_IDENTIFIER": bundle_id,
        "PRODUCT_NAME": '"$(TARGET_NAME)"', "SDKROOT": "iphoneos", "SWIFT_VERSION": "5.0", "TARGETED_DEVICE_FAMILY": '"1,2"',
        "SWIFT_EMIT_LOC_STRINGS": "YES", "INFOPLIST_KEY_CFBundleDisplayName": "Gremlets",
    }
    common.update(extra_settings)
    cfgs = []
    for c in ("Debug", "Release"):
        ci = uid("cfg", name, c)
        s = dict(common)
        if c == "Debug": s["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = '"DEBUG $(inherited)"'
        obj(ci, '{isa = XCBuildConfiguration; buildSettings = {%s}; name = %s; }' % (" ".join(f"{k} = {v};" for k, v in s.items()), c))
        cfgs.append(ci)
    cl = uid("cfglist", name)
    obj(cl, '{isa = XCConfigurationList; buildConfigurations = (%s); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; }' % ", ".join(cfgs))
    phases = [ps, pf, pr] + list(extra_phases)
    obj(t, '{isa = PBXNativeTarget; buildConfigurationList = %s; buildPhases = (%s); buildRules = (); dependencies = (%s); name = %s; packageProductDependencies = (%s); productName = %s; productReference = %s; productType = "%s"; }'
        % (cl, ", ".join(phases), ", ".join(deps), name, pkgdep, name, product, product_type))
    return t

def embed(key, target_t, target_name, product, subfolder, dst, phase_name):
    """A dependency on `target_t` and a copy phase that puts its product inside the parent."""
    proxy, dep, ebf, phase = uid("proxy", key), uid("dep", key), uid("bf", "embed", key), uid("phase", "embed", key)
    obj(proxy, '{isa = PBXContainerItemProxy; containerPortal = %s; proxyType = 1; remoteGlobalIDString = %s; remoteInfo = %s; }' % (PROJECT, target_t, target_name))
    obj(dep, '{isa = PBXTargetDependency; target = %s; targetProxy = %s; }' % (target_t, proxy))
    obj(ebf, '{isa = PBXBuildFile; fileRef = %s; settings = {ATTRIBUTES = (RemoveHeadersOnCopy, ); }; }' % product)
    obj(phase, '{isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = "%s"; dstSubfolderSpec = %d; files = (%s); name = "%s"; runOnlyForDeploymentPostprocessing = 0; }' % (dst, subfolder, ebf, phase_name))
    return dep, phase

widget_t = target("GremletsWidgetExtension", ["GremletsWidget", "Shared"], [("Shared", "Sprites"), ("Shared", "Art"), ("GremletsWidget", "PrivacyInfo.xcprivacy")], WIDGET_PRODUCT,
                  "com.apple.product-type.app-extension", core("widget"), "GremletsWidget/Info.plist",
                  "GremletsWidget/GremletsWidget.entitlements", WIDGET_ID,
                  {"SKIP_INSTALL": "YES", "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks"',
                   "INFOPLIST_KEY_NSHumanReadableCopyright": '""'})
app_deps, app_phases, all_targets = [], [], [widget_t]
dep, phase = embed("widget", widget_t, "GremletsWidgetExtension", WIDGET_PRODUCT, 13, "", "Embed Foundation Extensions")
app_deps.append(dep); app_phases.append(phase)

# The share extension ("Send to Claude" from any app's share sheet).
share_t = target("GremletsShareExtension", ["GremletsShare"], [("GremletsShare", "PrivacyInfo.xcprivacy")], SHARE_PRODUCT,
                 "com.apple.product-type.app-extension", core("share"), "GremletsShare/Info.plist",
                 "GremletsShare/GremletsShare.entitlements", SHARE_ID,
                 {"SKIP_INSTALL": "YES", "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks"',
                  "INFOPLIST_KEY_NSHumanReadableCopyright": '""', "INFOPLIST_KEY_CFBundleDisplayName": "Gremlets"},
                 extra_srcs=[("Shared", "CloudStore.swift"), ("Shared", "PhoneSender.swift"), ("Shared", "WidgetStore.swift")])
all_targets.append(share_t)
dep, phase = embed("share", share_t, "GremletsShareExtension", SHARE_PRODUCT, 13, "", "Embed Share Extension")
app_deps.append(dep); app_phases.append(phase)

# The watch app, with its complication inside, goes inside the iPhone app (Watch/).
if WATCH:
    watch_common = {"SDKROOT": "watchos", "WATCHOS_DEPLOYMENT_TARGET": "11.0", "TARGETED_DEVICE_FAMILY": "4"}
    wwidget_t = target("GremletsWatchWidgetExtension", ["GremletsWatchWidget", "WatchShared"], [("GremletsWatchWidget", "PrivacyInfo.xcprivacy")], WATCH_WIDGET_PRODUCT,
                       "com.apple.product-type.app-extension", core("watchwidget"), "GremletsWatchWidget/Info.plist",
                       "GremletsWatchWidget/GremletsWatchWidget.entitlements", WATCH_WIDGET_ID,
                       dict(watch_common, SKIP_INSTALL="YES",
                            LD_RUNPATH_SEARCH_PATHS='"$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks"'),
                       extra_srcs=[("Shared", "CloudStore.swift")])
    wdep, wphase = embed("watchwidget", wwidget_t, "GremletsWatchWidgetExtension", WATCH_WIDGET_PRODUCT, 13, "", "Embed Foundation Extensions")
    watch_t = target("GremletsWatch", ["GremletsWatch", "WatchShared"], [("GremletsWatch", "Assets.xcassets"), ("GremletsWatch", "PrivacyInfo.xcprivacy")], WATCH_PRODUCT, "com.apple.product-type.application",
                     core("watch"), "GremletsWatch/Info.plist", "GremletsWatch/GremletsWatch.entitlements", WATCH_ID,
                     dict(watch_common, SKIP_INSTALL="YES", INFOPLIST_KEY_WKCompanionAppBundleIdentifier=APP_ID, ASSETCATALOG_COMPILER_APPICON_NAME="AppIcon",
                          INFOPLIST_KEY_UISupportedInterfaceOrientations='"UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown"',
                          LD_RUNPATH_SEARCH_PATHS='"$(inherited) @executable_path/Frameworks"'),
                     deps=[wdep], extra_phases=[wphase], extra_srcs=[("Shared", "CloudStore.swift")])
    dep, phase = embed("watch", watch_t, "GremletsWatch", WATCH_PRODUCT, 16, "$(CONTENTS_FOLDER_PATH)/Watch", "Embed Watch Content")
    app_deps.append(dep); app_phases.append(phase)
    all_targets += [watch_t, wwidget_t]

app_t = target("Gremlets", ["GremletsApp", "Shared"], [("GremletsApp", "Assets.xcassets"), ("Shared", "Sprites"), ("Shared", "Art"), ("GremletsApp", "PrivacyInfo.xcprivacy")], APP_PRODUCT,
               "com.apple.product-type.application", core("app"), "GremletsApp/Info.plist", "GremletsApp/GremletsApp.entitlements", APP_ID,
               {"ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon", "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
                "INFOPLIST_KEY_UIApplicationSceneManifest_Generation": "YES", "INFOPLIST_KEY_UILaunchScreen_Generation": "YES",
                "INFOPLIST_KEY_UISupportedInterfaceOrientations": "UIInterfaceOrientationPortrait",
                "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad": '"UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"',
                "INFOPLIST_KEY_LSApplicationCategoryType": '"public.app-category.developer-tools"',
                "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/Frameworks"', "ENABLE_PREVIEWS": "YES"},
               deps=app_deps, extra_phases=app_phases)
all_targets = [app_t] + all_targets

pcfgs = []
for c in ("Debug", "Release"):
    ci = uid("pcfg", c)
    s = {"ALWAYS_SEARCH_USER_PATHS": "NO", "CLANG_ENABLE_MODULES": "YES", "ENABLE_STRICT_OBJC_MSGSEND": "YES",
         "ENABLE_USER_SCRIPT_SANDBOXING": "YES", "GCC_C_LANGUAGE_STANDARD": "gnu17", "IPHONEOS_DEPLOYMENT_TARGET": "26.0",
         "SDKROOT": "iphoneos", "SWIFT_COMPILATION_MODE": "wholemodule" if c == "Release" else "singlefile",
         "SWIFT_OPTIMIZATION_LEVEL": '"-O"' if c == "Release" else '"-Onone"',
         "DEBUG_INFORMATION_FORMAT": '"dwarf-with-dsym"' if c == "Release" else "dwarf",
         "ONLY_ACTIVE_ARCH": "NO" if c == "Release" else "YES", "VALIDATE_PRODUCT": "YES" if c == "Release" else "NO",
         "ENABLE_TESTABILITY": "NO" if c == "Release" else "YES", "COPY_PHASE_STRIP": "NO"}
    obj(ci, '{isa = XCBuildConfiguration; buildSettings = {%s}; name = %s; }' % (" ".join(f"{k} = {v};" for k, v in s.items()), c))
    pcfgs.append(ci)
pcl = uid("pcfglist")
obj(pcl, '{isa = XCConfigurationList; buildConfigurations = (%s); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; }' % ", ".join(pcfgs))
attrs = " ".join("%s = {CreatedOnToolsVersion = 15.0; };" % t for t in all_targets)
obj(PROJECT, '{isa = PBXProject; attributes = {BuildIndependentTargetsInParallel = 1; LastSwiftUpdateCheck = 1500; LastUpgradeCheck = 1500; TargetAttributes = {%s}; }; buildConfigurationList = %s; compatibilityVersion = "Xcode 14.0"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, Base); mainGroup = %s; packageReferences = (%s); productRefGroup = %s; projectDirPath = ""; projectRoot = ""; targets = (%s); }'
    % (attrs, pcl, MAIN, PKG, PRODUCTS, ", ".join(all_targets)))

out = "// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 60;\n\tobjects = {\n"
for i, b in sorted(objs):
    out += f"\t\t{i} = {b};\n"
out += f"\t}};\n\trootObject = {PROJECT};\n}}\n"
os.makedirs(os.path.join(ROOT, "Gremlets.xcodeproj"), exist_ok=True)
open(os.path.join(ROOT, "Gremlets.xcodeproj", "project.pbxproj"), "w").write(out)
print("wrote", len(objs), "objects", "(with the watch app)" if WATCH else "(no watch app)")

# A shared scheme named "Gremlets iPhone". Without it Xcode's automatic "Gremlets" scheme can pick the Mac app
# from the Swift package at the repo root (it has a product called Gremlets too) and try to build it for iOS.
SCHEME_DIR = os.path.join(ROOT, "Gremlets.xcodeproj", "xcshareddata", "xcschemes")
os.makedirs(SCHEME_DIR, exist_ok=True)
ref_xml = ('<BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "%s" BuildableName = "Gremlets.app" '
           'BlueprintName = "Gremlets" ReferencedContainer = "container:Gremlets.xcodeproj"/>' % app_t)
scheme = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1500" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            {ref_xml}
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         {ref_xml}
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration = "Release" shouldUseLaunchSchemeArgsEnv = "YES" savedToolIdentifier = "" useCustomWorkingDirectory = "NO" debugDocumentVersioning = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         {ref_xml}
      </BuildableProductRunnable>
   </ProfileAction>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES"/>
</Scheme>
"""
open(os.path.join(SCHEME_DIR, "Gremlets iPhone.xcscheme"), "w").write(scheme)
print("wrote scheme Gremlets iPhone")
