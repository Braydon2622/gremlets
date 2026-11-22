#!/usr/bin/env python3
"""Writes ios/Gremlets.xcodeproj/project.pbxproj (an iOS app + its WidgetKit extension, both using the
GremletsCore library from the Swift package at the repo root). Re-run after adding or removing source files:
    python3 ios/scripts/make-project.py
"""
import hashlib, os
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))  # ios/

def uid(*parts):
    return hashlib.md5("/".join(parts).encode()).hexdigest()[:24].upper()

APP_ID = "com.braydonhart.gremlets.ios"
WIDGET_ID = APP_ID + ".widget"
TEAM = "3X47URKK6N"  # Braydon Hart (the Apple Developer account); Xcode signs automatically with it

def swift_files(d):
    return sorted(f for f in os.listdir(os.path.join(ROOT, d)) if f.endswith(".swift"))

groups = {"GremletsApp": swift_files("GremletsApp"), "GremletsWidget": swift_files("GremletsWidget"), "Shared": swift_files("Shared")}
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
    ("Shared", "Sprites"): "folder",
}
for (g, f), t in extra.items():
    ref[(g, f)] = uid("ref", g, f)
    obj(ref[(g, f)], f'{{isa = PBXFileReference; lastKnownFileType = {t}; path = "{f}"; sourceTree = "<group>"; }}')
APP_PRODUCT, WIDGET_PRODUCT = uid("product", "app"), uid("product", "widget")
obj(APP_PRODUCT, '{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = Gremlets.app; sourceTree = BUILT_PRODUCTS_DIR; }')
obj(WIDGET_PRODUCT, '{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = GremletsWidgetExtension.appex; sourceTree = BUILT_PRODUCTS_DIR; }')

# Groups
MAIN, PRODUCTS = uid("group", "main"), uid("group", "products")
gid = {g: uid("group", g) for g in groups}
for g in groups:
    kids = [ref[k] for k in ref if k[0] == g]
    obj(gid[g], '{isa = PBXGroup; children = (%s); path = %s; sourceTree = "<group>"; }' % (", ".join(kids), g))
obj(PRODUCTS, '{isa = PBXGroup; children = (%s, %s); name = Products; sourceTree = "<group>"; }' % (APP_PRODUCT, WIDGET_PRODUCT))
obj(MAIN, '{isa = PBXGroup; children = (%s, %s); sourceTree = "<group>"; }' % (", ".join(gid.values()), PRODUCTS))

# Package
PKG, CORE_APP, CORE_WIDGET = uid("pkg"), uid("pkgdep", "app"), uid("pkgdep", "widget")
obj(PKG, '{isa = XCLocalSwiftPackageReference; relativePath = ..; }')
obj(CORE_APP, '{isa = XCSwiftPackageProductDependency; package = %s; productName = GremletsCore; }' % PKG)
obj(CORE_WIDGET, '{isa = XCSwiftPackageProductDependency; package = %s; productName = GremletsCore; }' % PKG)

def target(name, src_groups, resources, product, product_type, pkgdep, info, ents, bundle_id, extra_settings, deps=(), extra_phases=()):
    t = uid("target", name)
    bf = lambda *p: uid("bf", name, *p)
    srcs = []
    for g in src_groups:
        for f in groups[g]:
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
        "INFOPLIST_FILE": info, "GENERATE_INFOPLIST_FILE": "YES", "IPHONEOS_DEPLOYMENT_TARGET": "17.0",
        "MARKETING_VERSION": "1.0", "CURRENT_PROJECT_VERSION": "1", "PRODUCT_BUNDLE_IDENTIFIER": bundle_id,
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

PROJECT = uid("project")
widget_t = target("GremletsWidgetExtension", ["GremletsWidget", "Shared"], [("Shared", "Sprites")], WIDGET_PRODUCT,
                  "com.apple.product-type.app-extension", CORE_WIDGET, "GremletsWidget/Info.plist",
                  "GremletsWidget/GremletsWidget.entitlements", WIDGET_ID,
                  {"SKIP_INSTALL": "YES", "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks"',
                   "INFOPLIST_KEY_NSHumanReadableCopyright": '""'})
# The app embeds the widget.
proxy, dep, embed_bf, embed = uid("proxy"), uid("dep"), uid("bf", "embed"), uid("phase", "embed")
obj(proxy, '{isa = PBXContainerItemProxy; containerPortal = %s; proxyType = 1; remoteGlobalIDString = %s; remoteInfo = GremletsWidgetExtension; }' % (PROJECT, widget_t))
obj(dep, '{isa = PBXTargetDependency; target = %s; targetProxy = %s; }' % (widget_t, proxy))
obj(embed_bf, '{isa = PBXBuildFile; fileRef = %s; settings = {ATTRIBUTES = (RemoveHeadersOnCopy, ); }; }' % WIDGET_PRODUCT)
obj(embed, '{isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = ""; dstSubfolderSpec = 13; files = (%s); name = "Embed Foundation Extensions"; runOnlyForDeploymentPostprocessing = 0; }' % embed_bf)
app_t = target("Gremlets", ["GremletsApp", "Shared"], [("GremletsApp", "Assets.xcassets"), ("Shared", "Sprites")], APP_PRODUCT,
               "com.apple.product-type.application", CORE_APP, "GremletsApp/Info.plist", "GremletsApp/GremletsApp.entitlements", APP_ID,
               {"ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon", "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
                "INFOPLIST_KEY_UIApplicationSceneManifest_Generation": "YES", "INFOPLIST_KEY_UILaunchScreen_Generation": "YES",
                "INFOPLIST_KEY_UISupportedInterfaceOrientations": "UIInterfaceOrientationPortrait",
                "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad": '"UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"',
                "INFOPLIST_KEY_LSApplicationCategoryType": '"public.app-category.entertainment"',
                "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/Frameworks"', "ENABLE_PREVIEWS": "YES"},
               deps=[dep], extra_phases=[embed])

pcfgs = []
for c in ("Debug", "Release"):
    ci = uid("pcfg", c)
    s = {"ALWAYS_SEARCH_USER_PATHS": "NO", "CLANG_ENABLE_MODULES": "YES", "ENABLE_STRICT_OBJC_MSGSEND": "YES",
         "ENABLE_USER_SCRIPT_SANDBOXING": "YES", "GCC_C_LANGUAGE_STANDARD": "gnu17", "IPHONEOS_DEPLOYMENT_TARGET": "17.0",
         "SDKROOT": "iphoneos", "SWIFT_COMPILATION_MODE": "wholemodule" if c == "Release" else "singlefile",
         "SWIFT_OPTIMIZATION_LEVEL": '"-O"' if c == "Release" else '"-Onone"',
         "DEBUG_INFORMATION_FORMAT": '"dwarf-with-dsym"' if c == "Release" else "dwarf",
         "ONLY_ACTIVE_ARCH": "NO" if c == "Release" else "YES", "VALIDATE_PRODUCT": "YES" if c == "Release" else "NO",
         "ENABLE_TESTABILITY": "NO" if c == "Release" else "YES", "COPY_PHASE_STRIP": "NO"}
    obj(ci, '{isa = XCBuildConfiguration; buildSettings = {%s}; name = %s; }' % (" ".join(f"{k} = {v};" for k, v in s.items()), c))
    pcfgs.append(ci)
pcl = uid("pcfglist")
obj(pcl, '{isa = XCConfigurationList; buildConfigurations = (%s); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; }' % ", ".join(pcfgs))
obj(PROJECT, '{isa = PBXProject; attributes = {BuildIndependentTargetsInParallel = 1; LastSwiftUpdateCheck = 1500; LastUpgradeCheck = 1500; TargetAttributes = {%s = {CreatedOnToolsVersion = 15.0; }; %s = {CreatedOnToolsVersion = 15.0; }; }; }; buildConfigurationList = %s; compatibilityVersion = "Xcode 14.0"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, Base); mainGroup = %s; packageReferences = (%s); productRefGroup = %s; projectDirPath = ""; projectRoot = ""; targets = (%s, %s); }'
    % (app_t, widget_t, pcl, MAIN, PKG, PRODUCTS, app_t, widget_t))

out = "// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 60;\n\tobjects = {\n"
for i, b in sorted(objs):
    out += f"\t\t{i} = {b};\n"
out += f"\t}};\n\trootObject = {PROJECT};\n}}\n"
os.makedirs(os.path.join(ROOT, "Gremlets.xcodeproj"), exist_ok=True)
open(os.path.join(ROOT, "Gremlets.xcodeproj", "project.pbxproj"), "w").write(out)
print("wrote", len(objs), "objects")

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
