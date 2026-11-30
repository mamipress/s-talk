#!/usr/bin/env python3
"""Writes STalk.xcodeproj (project.pbxproj and shared schemes) from the source directories.

Run it again after adding or removing files in Sources/STalkApp or Sources/STalkRunner:
    python3 Packaging/Xcode/generate.py
The project has three targets:
    s-talk   the IDE as an application (Sources/STalkApp)
    Runner   the command-line runtime the IDE embeds for File > Export as Application (Sources/STalkRunner)
    App      an application made from an s-talk project; its settings are in App.xcconfig
All of them link the libraries of the Swift package at the repository root.
"""
import hashlib, os

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.normpath(os.path.join(HERE, "../.."))
PROJ = os.path.join(HERE, "STalk.xcodeproj")

def uid(*parts):
    return hashlib.md5("/".join(parts).encode()).hexdigest()[:24].upper()

def q(s):
    safe = s and all(c.isalnum() or c in "._/" for c in s)
    return s if safe else '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'

def swift_files(directory):
    d = os.path.join(REPO, directory)
    return sorted(f for f in os.listdir(d) if f.endswith(".swift"))

objects = {}          # id -> (isa, text of the body)
def add(key, isa, body):
    i = uid(key)
    objects[i] = (isa, body)
    return i

def lst(ids, indent="\t\t\t\t"):
    return "(\n" + "".join(f"{indent}{i},\n" for i in ids) + indent[:-1] + ")"

def settings(d, indent="\t\t\t\t"):
    out = "{\n"
    for k in sorted(d):
        v = d[k]
        out += f"{indent}{k} = " + (lst([q(x) for x in v], indent + "\t") if isinstance(v, list) else q(v)) + ";\n"
    return out + indent[:-1] + "}"

# --- file references and groups -------------------------------------------------------------------------
def file_ref(path, kind=None):
    kind = kind or {".swift": "sourcecode.swift", ".plist": "text.plist.xml", ".xcconfig": "text.xcconfig",
                    ".icns": "image.icns", ".entitlements": "text.plist.entitlements"}[os.path.splitext(path)[1]]
    return add("ref/" + path, "PBXFileReference",
               f"lastKnownFileType = {kind}; name = {q(os.path.basename(path))}; path = {q(path)}; sourceTree = SOURCE_ROOT;")

def group(key, name, children):
    return add("group/" + key, "PBXGroup", f"children = {lst(children)}; name = {q(name)}; sourceTree = \"<group>\";")

ide_sources = {f: file_ref("../../Sources/STalkApp/" + f) for f in swift_files("Sources/STalkApp")}
runner_sources = {f: file_ref("../../Sources/STalkRunner/" + f) for f in swift_files("Sources/STalkRunner")}
ide_plist = file_ref("IDE-Info.plist")
app_plist = file_ref("App-Info.plist")
app_config = file_ref("App.xcconfig")
ide_icon = file_ref("../Resources/s-talk.icns")
ide_entitlements = file_ref("../entitlements-ide.plist")
app_entitlements = file_ref("../entitlements.plist")

products = {}
def product(key, name, kind):
    products[key] = add("product/" + key, "PBXFileReference",
                        f"explicitFileType = {kind}; includeInIndex = 0; path = {q(name)}; sourceTree = BUILT_PRODUCTS_DIR;")
product("ide", "s-talk.app", "wrapper.application")
product("runner", "STalkRunner", '"compiled.mach-o.executable"')
product("app", "App.app", "wrapper.application")

main_group = group("main", "STalk", [
    group("ide", "IDE (Sources/STalkApp)", list(ide_sources.values())),
    group("runner", "Runner (Sources/STalkRunner)", list(runner_sources.values())),
    group("config", "Settings", [app_config, app_plist, ide_plist, ide_icon, ide_entitlements, app_entitlements]),
    group("products", "Products", list(products.values())),
])

# --- the Swift package at the repository root ---------------------------------------------------------------
package = add("package", "XCLocalSwiftPackageReference", 'relativePath = "../..";')
def package_products(target, names):
    deps, builds = [], []
    for n in names:
        d = add(f"dep/{target}/{n}", "XCSwiftPackageProductDependency", f"productName = {n};")
        deps.append(d)
        builds.append(add(f"depbuild/{target}/{n}", "PBXBuildFile", f"productRef = {d};"))
    return deps, builds

# --- build phases ---------------------------------------------------------------------------------------------
def sources_phase(target, refs):
    files = [add(f"build/{target}/{name}", "PBXBuildFile", f"fileRef = {ref};") for name, ref in refs.items()]
    return add(f"sources/{target}", "PBXSourcesBuildPhase", f"buildActionMask = 2147483647; files = {lst(files)}; runOnlyForDeploymentPostprocessing = 0;")

def frameworks_phase(target, builds):
    return add(f"frameworks/{target}", "PBXFrameworksBuildPhase", f"buildActionMask = 2147483647; files = {lst(builds)}; runOnlyForDeploymentPostprocessing = 0;")

def resources_phase(target, refs):
    files = [add(f"res/{target}/{r}", "PBXBuildFile", f"fileRef = {r};") for r in refs]
    return add(f"resources/{target}", "PBXResourcesBuildPhase", f"buildActionMask = 2147483647; files = {lst(files)}; runOnlyForDeploymentPostprocessing = 0;")

def script_phase(target, name, script):
    return add(f"script/{target}/{name}", "PBXShellScriptBuildPhase",
               f"alwaysOutOfDate = 1; buildActionMask = 2147483647; files = (\n\t\t\t); inputPaths = (\n\t\t\t); name = {q(name)}; "
               f"outputPaths = (\n\t\t\t); runOnlyForDeploymentPostprocessing = 0; shellPath = /bin/bash; shellScript = {q(script)};")

IDE_SCRIPT = """set -euo pipefail
# File > Export as Application needs the runtime and the packaging scripts inside the IDE (same layout as make-ide-app.sh).
source "$SRCROOT/../lib.sh"
contents="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH"
mkdir -p "$contents/Helpers" "$contents/Resources/Packaging/Resources/Licenses"
cp "$BUILT_PRODUCTS_DIR/STalkRunner" "$contents/Helpers/STalkRunner"
cp "$SRCROOT/../make-app.sh" "$SRCROOT/../lib.sh" "$SRCROOT/../entitlements.plist" "$contents/Resources/Packaging/"
cp "$SRCROOT/../Resources/app-default.icns" "$contents/Resources/Packaging/Resources/"
cp "$SRCROOT"/../Resources/Licenses/* "$contents/Resources/Packaging/Resources/Licenses/"
pk_copy_licenses "$SRCROOT/.." "$contents/Resources"
# The helper is signed here; Xcode signs the application itself afterwards.
codesign --force --options runtime --timestamp=none --entitlements "$SRCROOT/../entitlements.plist" -s "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$contents/Helpers/STalkRunner"
"""

APP_SCRIPT = """set -euo pipefail
# Copies the s-talk project named in App.xcconfig into the application (same layout as make-app.sh).
source "$SRCROOT/../lib.sh"
case "$STALK_PROJECT" in /*) project="$STALK_PROJECT" ;; *) project="$SRCROOT/$STALK_PROJECT" ;; esac
[ -d "$project" ] || { echo "error: STALK_PROJECT in App.xcconfig is not a directory: $project"; exit 1; }
ls "$project"/*.st >/dev/null 2>&1 || { echo "error: no .st files in $project"; exit 1; }
# Stop when Packages/ does not match stalk.lock, checked by the runner just built (Xcode signs it later, so an
# ad-hoc signed copy runs the check).
check="$(mktemp -d "${TMPDIR:-/tmp}/stalk-check.XXXXXX")"
cp "$TARGET_BUILD_DIR/$EXECUTABLE_PATH" "$check/STalkRunner"
codesign --force --sign - "$check/STalkRunner" >/dev/null 2>&1
pk_check_packages "$check/STalkRunner" "$project"
rm -rf "$check"
resources="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
rm -rf "$resources/Project"
mkdir -p "$resources/Project"
rs=(-a --delete --exclude '.*')
[ -f "$project/.gitignore" ] && rs+=(--exclude-from "$project/.gitignore")
rsync "${rs[@]}" "$project/" "$resources/Project/"
# Packages/ always goes in (even when .gitignore lists it).
pk_copy_packages "$project" "$resources/Project"
case "$STALK_ICON" in /*) icon="$STALK_ICON" ;; *) icon="$SRCROOT/$STALK_ICON" ;; esac
pk_icon "$icon" "$resources/AppIcon.icns"
pk_copy_licenses "$SRCROOT/.." "$resources"
"""

# --- configurations ---------------------------------------------------------------------------------------------
COMMON = {
    "ALWAYS_SEARCH_USER_PATHS": "NO", "CLANG_ENABLE_MODULES": "YES", "CODE_SIGN_STYLE": "Automatic",
    "CODE_SIGN_IDENTITY": "-", "DEVELOPMENT_TEAM": "", "ENABLE_HARDENED_RUNTIME": "YES",
    "ENABLE_USER_SCRIPT_SANDBOXING": "NO", "MACOSX_DEPLOYMENT_TARGET": "14.0", "SDKROOT": "macosx",
    "SWIFT_VERSION": "5.0", "GENERATE_INFOPLIST_FILE": "NO",
    # Large main-thread stack for deep Smalltalk recursion (see bigStack in Package.swift).
    "OTHER_LDFLAGS": ["-Wl,-stack_size,0x20000000"],
    "MARKETING_VERSION": "0.5.0", "CURRENT_PROJECT_VERSION": "1",
    # Debug builds would otherwise put the code into a "debug dylib", where -stack_size is not allowed.
    "ENABLE_DEBUG_DYLIB": "NO",
}
DEBUG = {"DEBUG_INFORMATION_FORMAT": "dwarf", "ONLY_ACTIVE_ARCH": "YES", "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
         "GCC_OPTIMIZATION_LEVEL": "0", "ENABLE_TESTABILITY": "YES", "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG"}
RELEASE = {"DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym", "SWIFT_OPTIMIZATION_LEVEL": "-O", "SWIFT_COMPILATION_MODE": "wholemodule"}

def config_list(key, target_settings, base=None):
    ids = []
    for name, extra in (("Debug", DEBUG), ("Release", RELEASE)):
        s = dict(target_settings)
        if key == "project":
            s.update(extra)
        ref = f"baseConfigurationReference = {base}; " if base else ""
        ids.append(add(f"config/{key}/{name}", "XCBuildConfiguration", f"{ref}buildSettings = {settings(s)}; name = {name};"))
    return add(f"configlist/{key}", "XCConfigurationList",
               f"buildConfigurations = {lst(ids)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;")

# --- targets -------------------------------------------------------------------------------------------------------
def target(key, name, product_type, phases, deps, product_key, configs, dependencies=()):
    return add("target/" + key, "PBXNativeTarget",
               f"buildConfigurationList = {configs}; buildPhases = {lst(phases)}; buildRules = (\n\t\t\t); "
               f"dependencies = {lst(list(dependencies))}; name = {q(name)}; packageProductDependencies = {lst(deps)}; "
               f"productName = {q(name)}; productReference = {products[product_key]}; productType = {q(product_type)};")

runner_deps, runner_builds = package_products("runner", ["STalkKit", "STalkUI", "STalkSwiftUIX"])
runner_target = target("runner", "Runner", "com.apple.product-type.tool",
    [sources_phase("runner", runner_sources), frameworks_phase("runner", runner_builds)], runner_deps, "runner",
    config_list("runner", {"PRODUCT_NAME": "STalkRunner", "PRODUCT_MODULE_NAME": "STalkRunnerTool",
                           "CODE_SIGN_ENTITLEMENTS": "../entitlements.plist", "SKIP_INSTALL": "YES",
                           "PRODUCT_BUNDLE_IDENTIFIER": "com.mamipress.s-talk.runner"}))

project_id = uid("project")
proxy = add("proxy/runner", "PBXContainerItemProxy",
            f"containerPortal = {project_id}; proxyType = 1; remoteGlobalIDString = {runner_target}; remoteInfo = Runner;")
runner_dependency = add("targetdep/runner", "PBXTargetDependency", f"target = {runner_target}; targetProxy = {proxy};")

ide_deps, ide_builds = package_products("ide", ["STalkKit", "STalkUI", "STalkBuilder", "STalkSwiftUIX", "STalkPackages", "STalkPackagesUI"])
ide_target = target("ide", "s-talk", "com.apple.product-type.application",
    [sources_phase("ide", ide_sources), frameworks_phase("ide", ide_builds), resources_phase("ide", [ide_icon]),
     script_phase("ide", "Embed the runner and the packaging scripts", IDE_SCRIPT)], ide_deps, "ide",
    config_list("ide", {"PRODUCT_NAME": "s-talk", "PRODUCT_MODULE_NAME": "STalkIDE", "INFOPLIST_FILE": "IDE-Info.plist",
                        "PRODUCT_BUNDLE_IDENTIFIER": "com.mamipress.s-talk.ide", "CODE_SIGN_ENTITLEMENTS": "../entitlements-ide.plist",
                        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/../Frameworks"]}),
    dependencies=[runner_dependency])

app_deps, app_builds = package_products("app", ["STalkKit", "STalkUI", "STalkSwiftUIX"])
app_target = target("app", "App", "com.apple.product-type.application",
    [sources_phase("app", runner_sources), frameworks_phase("app", app_builds),
     script_phase("app", "Copy the s-talk project, icon and licences", APP_SCRIPT)], app_deps, "app",
    # Name, bundle identifier, version, project directory and icon come from App.xcconfig.
    config_list("app", {"PRODUCT_NAME": "$(APP_NAME)", "PRODUCT_MODULE_NAME": "STalkBundledApp", "INFOPLIST_FILE": "App-Info.plist",
                        "CODE_SIGN_ENTITLEMENTS": "../entitlements.plist",
                        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/../Frameworks"]}, base=app_config))

objects[project_id] = ("PBXProject",
    f"attributes = {{BuildIndependentTargetsInParallel = 1; LastUpgradeCheck = 1600;}}; "
    f"buildConfigurationList = {config_list('project', COMMON)}; compatibilityVersion = \"Xcode 15.0\"; developmentRegion = en; "
    f"hasScannedForEncodings = 0; knownRegions = (\n\t\t\t\ten,\n\t\t\t\tBase,\n\t\t\t); mainGroup = {main_group}; "
    f"packageReferences = {lst([package])}; productRefGroup = {uid('group/products')}; projectDirPath = \"\"; projectRoot = \"\"; "
    f"targets = {lst([ide_target, app_target, runner_target])};")

# --- write ---------------------------------------------------------------------------------------------------------
out = "// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 60;\n\tobjects = {\n"
for isa in sorted({v[0] for v in objects.values()}):
    out += f"\n/* Begin {isa} section */\n"
    for i in sorted(k for k, v in objects.items() if v[0] == isa):
        out += f"\t\t{i} = {{isa = {isa}; {objects[i][1]} }};\n"
    out += f"/* End {isa} section */\n"
out += f"\t}};\n\trootObject = {project_id};\n}}\n"
os.makedirs(PROJ, exist_ok=True)
open(os.path.join(PROJ, "project.pbxproj"), "w").write(out)

SCHEME = """<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1600" version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "NO" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{id}" BuildableName = "{product}" BlueprintName = "{name}" ReferencedContainer = "container:STalk.xcodeproj"/>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv = "YES"/>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{id}" BuildableName = "{product}" BlueprintName = "{name}" ReferencedContainer = "container:STalk.xcodeproj"/>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration = "Release" shouldUseLaunchSchemeArgsEnv = "YES" savedToolIdentifier = "" useCustomWorkingDirectory = "NO" debugDocumentVersioning = "YES"/>
   <AnalyzeAction buildConfiguration = "Debug"/>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES"/>
</Scheme>
"""
schemes = os.path.join(PROJ, "xcshareddata", "xcschemes")
os.makedirs(schemes, exist_ok=True)
for name, tid, prod in (("s-talk", ide_target, "s-talk.app"), ("App", app_target, "App.app")):
    open(os.path.join(schemes, name + ".xcscheme"), "w").write(SCHEME.format(id=tid, name=name, product=prod))
print("wrote", os.path.relpath(PROJ, REPO), f"({len(ide_sources)} IDE sources, {len(runner_sources)} runner sources)")
