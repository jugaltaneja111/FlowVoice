#!/usr/bin/env python3
"""Generate a ready-to-open FlowVoice.xcodeproj without requiring XcodeGen."""

from __future__ import annotations

import hashlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "FlowVoice.xcodeproj"


def xid(name: str) -> str:
    return hashlib.sha1(name.encode("utf-8")).hexdigest()[:24].upper()


def collect(relative: str, suffixes: tuple[str, ...]) -> list[str]:
    base = ROOT / relative
    files: list[str] = []
    for path in sorted(base.rglob("*")):
        if path.is_file() and path.suffix in suffixes:
            files.append(str(path.relative_to(ROOT)))
    return files


def pbx_path(path: str) -> str:
    if any(ch in path for ch in " +-"):
        return f'"{path}"'
    return path


def main() -> None:
    app_sources = collect("FlowVoice", (".swift",))
    keyboard_sources = collect("FlowVoiceKeyboard", (".swift",))
    app_resources = [
        "FlowVoice/Resources/Assets.xcassets",
    ]
    app_support = [
        "FlowVoice/Supporting/Info.plist",
        "FlowVoice/Supporting/FlowVoice.entitlements",
    ]
    keyboard_support = [
        "FlowVoiceKeyboard/Supporting/Info.plist",
        "FlowVoiceKeyboard/Supporting/FlowVoiceKeyboard.entitlements",
    ]

    objects: list[str] = []

    def add(text: str) -> None:
        objects.append(text)

    file_refs: dict[str, str] = {}

    def file_ref(path: str, last_known: str) -> str:
        if path in file_refs:
            return file_refs[path]
        ident = xid(f"fileref:{path}")
        file_refs[path] = ident
        name = Path(path).name
        add(
            f"\t\t{ident} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {last_known}; path = {pbx_path(name)}; sourceTree = \"<group>\"; }};"
        )
        return ident

    def last_known_type(path: str) -> str:
        if path.endswith(".swift"):
            return "sourcecode.swift"
        if path.endswith(".plist"):
            return "text.plist.xml"
        if path.endswith(".entitlements"):
            return "text.plist.entitlements"
        if path.endswith(".xcassets"):
            return "folder.assetcatalog"
        if path.endswith(".appex"):
            return "wrapper.app-extension"
        if path.endswith(".app"):
            return "wrapper.application"
        return "text"

    build_files: dict[str, str] = {}

    def build_file(path: str, extra: str = "") -> str:
        key = f"{path}:{extra}"
        if key in build_files:
            return build_files[key]
        ident = xid(f"build:{key}")
        build_files[key] = ident
        ref = file_refs[path]
        name = Path(path).name
        suffix = f" {extra}" if extra else ""
        add(
            f"\t\t{ident} /* {name} in build */ = {{isa = PBXBuildFile; fileRef = {ref} /* {name} */;{suffix} }};"
        )
        return ident

    for path in app_sources + keyboard_sources + app_resources + app_support + keyboard_support:
        file_ref(path, last_known_type(path))

    app_product = xid("product:FlowVoice.app")
    keyboard_product = xid("product:FlowVoiceKeyboard.appex")
    add(
        f"\t\t{app_product} /* FlowVoice.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = FlowVoice.app; sourceTree = BUILT_PRODUCTS_DIR; }};"
    )
    add(
        f"\t\t{keyboard_product} /* FlowVoiceKeyboard.appex */ = {{isa = PBXFileReference; explicitFileType = \"wrapper.app-extension\"; includeInIndex = 0; path = FlowVoiceKeyboard.appex; sourceTree = BUILT_PRODUCTS_DIR; }};"
    )

    package_ref = xid("package:FlowVoiceCore")
    package_product_app = xid("package-product:app:FlowVoiceCore")
    package_product_keyboard = xid("package-product:keyboard:FlowVoiceCore")
    package_build_app = xid("package-build:app:FlowVoiceCore")
    package_build_keyboard = xid("package-build:keyboard:FlowVoiceCore")

    add(
        f"""\t\t{package_ref} /* XCLocalSwiftPackageReference "Packages/FlowVoiceCore" */ = {{
			isa = XCLocalSwiftPackageReference;
			relativePath = Packages/FlowVoiceCore;
		}};"""
    )
    add(
        f"""\t\t{package_product_app} /* FlowVoiceCore */ = {{
			isa = XCSwiftPackageProductDependency;
			package = {package_ref} /* XCLocalSwiftPackageReference "Packages/FlowVoiceCore" */;
			productName = FlowVoiceCore;
		}};"""
    )
    add(
        f"""\t\t{package_product_keyboard} /* FlowVoiceCore */ = {{
			isa = XCSwiftPackageProductDependency;
			package = {package_ref} /* XCLocalSwiftPackageReference "Packages/FlowVoiceCore" */;
			productName = FlowVoiceCore;
		}};"""
    )
    add(
        f"\t\t{package_build_app} /* FlowVoiceCore in Frameworks */ = {{isa = PBXBuildFile; productRef = {package_product_app} /* FlowVoiceCore */; }};"
    )
    add(
        f"\t\t{package_build_keyboard} /* FlowVoiceCore in Frameworks */ = {{isa = PBXBuildFile; productRef = {package_product_keyboard} /* FlowVoiceCore */; }};"
    )

    embed_keyboard = xid("embed:keyboard")
    add(
        f"\t\t{embed_keyboard} /* FlowVoiceKeyboard.appex in Embed Foundation Extensions */ = {{isa = PBXBuildFile; fileRef = {keyboard_product} /* FlowVoiceKeyboard.appex */; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};"
    )

    for path in app_sources:
        build_file(path)
    for path in keyboard_sources:
        build_file(path)
    for path in app_resources:
        build_file(path)

    def group(name: str, children: list[str], path: str | None = None) -> str:
        ident = xid(f"group:{name}:{path or ''}")
        child_lines = "\n".join(f"\t\t\t\t{child}," for child in children)
        path_line = f"\n\t\t\tpath = {pbx_path(path)};" if path else ""
        add(
            f"""\t\t{ident} /* {name} */ = {{
			isa = PBXGroup;
			children = (
{child_lines}
			);{path_line}
			sourceTree = "<group>";
		}};"""
        )
        return ident

    def nested_groups(prefix: str, files: list[str]) -> str:
        # Build a tree of groups matching directories under prefix.
        tree: dict = {}
        for file in files:
            parts = Path(file).parts
            node = tree
            for part in parts[:-1]:
                node = node.setdefault(part, {})
            node.setdefault("_files", []).append(file)

        def emit(node: dict, name: str, path: str | None) -> str:
            children: list[str] = []
            for key in sorted(k for k in node.keys() if k != "_files"):
                children.append(emit(node[key], key, key))
            for file in node.get("_files", []):
                children.append(f"{file_refs[file]} /* {Path(file).name} */")
            return group(f"{prefix}:{name}:{path}", children, path)

        # prefix itself is the root folder name
        root_name = Path(prefix).name
        return emit(tree.get(root_name, tree), root_name, root_name)

    app_group = nested_groups("FlowVoice", app_sources + app_resources + app_support)
    keyboard_group = nested_groups(
        "FlowVoiceKeyboard", keyboard_sources + keyboard_support
    )
    products_group = group(
        "Products",
        [
            f"{app_product} /* FlowVoice.app */",
            f"{keyboard_product} /* FlowVoiceKeyboard.appex */",
        ],
        None,
    )
    packages_group = group(
        "Packages",
        [],
        None,
    )
    # Point Packages group at the local package folder for visibility.
    package_folder_ref = xid("fileref:Packages/FlowVoiceCore")
    add(
        f"\t\t{package_folder_ref} /* FlowVoiceCore */ = {{isa = PBXFileReference; lastKnownFileType = folder; name = FlowVoiceCore; path = Packages/FlowVoiceCore; sourceTree = \"<group>\"; }};"
    )
    # Recreate packages group with the folder ref. Simpler to just include it in main group.

    main_group = group(
        "Root",
        [
            f"{app_group} /* FlowVoice */",
            f"{keyboard_group} /* FlowVoiceKeyboard */",
            f"{package_folder_ref} /* FlowVoiceCore */",
            f"{products_group} /* Products */",
        ],
    )

    app_sources_phase = xid("phase:app:sources")
    app_frameworks_phase = xid("phase:app:frameworks")
    app_resources_phase = xid("phase:app:resources")
    app_embed_phase = xid("phase:app:embed")
    keyboard_sources_phase = xid("phase:keyboard:sources")
    keyboard_frameworks_phase = xid("phase:keyboard:frameworks")
    keyboard_resources_phase = xid("phase:keyboard:resources")

    def phase(ident: str, isa: str, name: str, files: list[str], extra: str = "") -> None:
        file_lines = "\n".join(f"\t\t\t\t{item}," for item in files)
        add(
            f"""\t\t{ident} /* {name} */ = {{
			isa = {isa};
			buildActionMask = 2147483647;
			files = (
{file_lines}
			);
			runOnlyForDeploymentPostprocessing = 0;{extra}
		}};"""
        )

    phase(
        app_sources_phase,
        "PBXSourcesBuildPhase",
        "Sources",
        [f"{build_files[f'{path}:']} /* {Path(path).name} in Sources */" for path in app_sources],
    )
    phase(
        app_frameworks_phase,
        "PBXFrameworksBuildPhase",
        "Frameworks",
        [f"{package_build_app} /* FlowVoiceCore in Frameworks */"],
    )
    phase(
        app_resources_phase,
        "PBXResourcesBuildPhase",
        "Resources",
        [f"{build_files[f'{path}:']} /* {Path(path).name} in Resources */" for path in app_resources],
    )
    phase(
        app_embed_phase,
        "PBXCopyFilesBuildPhase",
        "Embed Foundation Extensions",
        [f"{embed_keyboard} /* FlowVoiceKeyboard.appex in Embed Foundation Extensions */"],
        extra='\n\t\t\tdstPath = "";\n\t\t\tdstSubfolderSpec = 13;\n\t\t\tname = "Embed Foundation Extensions";',
    )
    phase(
        keyboard_sources_phase,
        "PBXSourcesBuildPhase",
        "Sources",
        [f"{build_files[f'{path}:']} /* {Path(path).name} in Sources */" for path in keyboard_sources],
    )
    phase(
        keyboard_frameworks_phase,
        "PBXFrameworksBuildPhase",
        "Frameworks",
        [f"{package_build_keyboard} /* FlowVoiceCore in Frameworks */"],
    )
    phase(keyboard_resources_phase, "PBXResourcesBuildPhase", "Resources", [])

    container_proxy = xid("proxy:keyboard")
    target_dependency = xid("dependency:keyboard")
    keyboard_target = xid("target:FlowVoiceKeyboard")
    app_target = xid("target:FlowVoice")
    project_id = xid("project:FlowVoice")

    add(
        f"""\t\t{container_proxy} /* PBXContainerItemProxy */ = {{
			isa = PBXContainerItemProxy;
			containerPortal = {project_id} /* Project object */;
			proxyType = 1;
			remoteGlobalIDString = {keyboard_target};
			remoteInfo = FlowVoiceKeyboard;
		}};"""
    )
    add(
        f"""\t\t{target_dependency} /* PBXTargetDependency */ = {{
			isa = PBXTargetDependency;
			target = {keyboard_target} /* FlowVoiceKeyboard */;
			targetProxy = {container_proxy} /* PBXContainerItemProxy */;
		}};"""
    )

    app_config_list = xid("configlist:app")
    keyboard_config_list = xid("configlist:keyboard")
    project_config_list = xid("configlist:project")
    app_debug = xid("config:app:debug")
    app_release = xid("config:app:release")
    keyboard_debug = xid("config:keyboard:debug")
    keyboard_release = xid("config:keyboard:release")
    project_debug = xid("config:project:debug")
    project_release = xid("config:project:release")

    common_project = """
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ENABLE_MODULES = YES;
				CLANG_ENABLE_OBJC_ARC = YES;
				COPY_PHASE_STRIP = NO;
				DEBUG_INFORMATION_FORMAT = dwarf;
				ENABLE_STRICT_OBJC_MSGSEND = YES;
				GCC_NO_COMMON_BLOCKS = YES;
				IPHONEOS_DEPLOYMENT_TARGET = 17.0;
				SDKROOT = iphoneos;
				SWIFT_VERSION = 5.9;
				TARGETED_DEVICE_FAMILY = 1;
"""
    add(
        f"""\t\t{project_debug} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{{common_project}
				ENABLE_TESTABILITY = YES;
				ONLY_ACTIVE_ARCH = YES;
				SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;
				SWIFT_OPTIMIZATION_LEVEL = "-Onone";
			}};
			name = Debug;
		}};"""
    )
    add(
        f"""\t\t{project_release} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{{common_project}
				SWIFT_COMPILATION_MODE = wholemodule;
				VALIDATE_PRODUCT = YES;
			}};
			name = Release;
		}};"""
    )

    def target_config(ident: str, name: str, settings: str) -> None:
        add(
            f"""\t\t{ident} /* {name} */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
{settings}
			}};
			name = {name};
		}};"""
        )

    app_settings = """
				ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
				CODE_SIGN_ENTITLEMENTS = FlowVoice/Supporting/FlowVoice.entitlements;
				CODE_SIGN_STYLE = Automatic;
				CURRENT_PROJECT_VERSION = 5;
				GENERATE_INFOPLIST_FILE = NO;
				INFOPLIST_FILE = FlowVoice/Supporting/Info.plist;
				LD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/Frameworks";
				MARKETING_VERSION = 1.2.0;
				PRODUCT_BUNDLE_IDENTIFIER = com.jugaltaneja.flowvoice;
				PRODUCT_NAME = "$(TARGET_NAME)";
				SWIFT_EMIT_LOC_STRINGS = YES;
				TARGETED_DEVICE_FAMILY = 1;
"""
    keyboard_settings = """
				CODE_SIGN_ENTITLEMENTS = FlowVoiceKeyboard/Supporting/FlowVoiceKeyboard.entitlements;
				CODE_SIGN_STYLE = Automatic;
				CURRENT_PROJECT_VERSION = 5;
				GENERATE_INFOPLIST_FILE = NO;
				INFOPLIST_FILE = FlowVoiceKeyboard/Supporting/Info.plist;
				LD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks";
				MARKETING_VERSION = 1.2.0;
				PRODUCT_BUNDLE_IDENTIFIER = com.jugaltaneja.flowvoice.keyboard;
				PRODUCT_NAME = "$(TARGET_NAME)";
				APPLICATION_EXTENSION_API_ONLY = YES;
				SKIP_INSTALL = YES;
				SWIFT_EMIT_LOC_STRINGS = YES;
				TARGETED_DEVICE_FAMILY = 1;
"""
    target_config(app_debug, "Debug", app_settings)
    target_config(app_release, "Release", app_settings)
    target_config(keyboard_debug, "Debug", keyboard_settings)
    target_config(keyboard_release, "Release", keyboard_settings)

    def config_list(ident: str, debug: str, release: str, name: str) -> None:
        add(
            f"""\t\t{ident} /* Build configuration list for {name} */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{debug} /* Debug */,
				{release} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};"""
        )

    config_list(project_config_list, project_debug, project_release, "PBXProject")
    config_list(app_config_list, app_debug, app_release, "FlowVoice")
    config_list(keyboard_config_list, keyboard_debug, keyboard_release, "FlowVoiceKeyboard")

    add(
        f"""\t\t{keyboard_target} /* FlowVoiceKeyboard */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {keyboard_config_list} /* Build configuration list for FlowVoiceKeyboard */;
			buildPhases = (
				{keyboard_sources_phase} /* Sources */,
				{keyboard_frameworks_phase} /* Frameworks */,
				{keyboard_resources_phase} /* Resources */,
			);
			buildRules = (
			);
			dependencies = (
			);
			name = FlowVoiceKeyboard;
			packageProductDependencies = (
				{package_product_keyboard} /* FlowVoiceCore */,
			);
			productName = FlowVoiceKeyboard;
			productReference = {keyboard_product} /* FlowVoiceKeyboard.appex */;
			productType = "com.apple.product-type.app-extension";
		}};"""
    )
    add(
        f"""\t\t{app_target} /* FlowVoice */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {app_config_list} /* Build configuration list for FlowVoice */;
			buildPhases = (
				{app_sources_phase} /* Sources */,
				{app_frameworks_phase} /* Frameworks */,
				{app_resources_phase} /* Resources */,
				{app_embed_phase} /* Embed Foundation Extensions */,
			);
			buildRules = (
			);
			dependencies = (
				{target_dependency} /* PBXTargetDependency */,
			);
			name = FlowVoice;
			packageProductDependencies = (
				{package_product_app} /* FlowVoiceCore */,
			);
			productName = FlowVoice;
			productReference = {app_product} /* FlowVoice.app */;
			productType = "com.apple.product-type.application";
		}};"""
    )
    add(
        f"""\t\t{project_id} /* Project object */ = {{
			isa = PBXProject;
			attributes = {{
				BuildIndependentTargetsInParallel = 1;
				LastSwiftUpdateCheck = 1500;
				LastUpgradeCheck = 1500;
				TargetAttributes = {{
					{app_target} = {{
						CreatedOnToolsVersion = 15.0;
					}};
					{keyboard_target} = {{
						CreatedOnToolsVersion = 15.0;
					}};
				}};
			}};
			buildConfigurationList = {project_config_list} /* Build configuration list for PBXProject */;
			compatibilityVersion = "Xcode 14.0";
			developmentRegion = en;
			hasScannedForEncodings = 0;
			knownRegions = (
				en,
				Base,
			);
			mainGroup = {main_group} /* Root */;
			packageReferences = (
				{package_ref} /* XCLocalSwiftPackageReference "Packages/FlowVoiceCore" */,
			);
			productRefGroup = {products_group} /* Products */;
			projectDirPath = "";
			projectRoot = "";
			targets = (
				{app_target} /* FlowVoice */,
				{keyboard_target} /* FlowVoiceKeyboard */,
			);
		}};"""
    )

    PROJECT.mkdir(parents=True, exist_ok=True)
    (PROJECT / "project.xcworkspace").mkdir(parents=True, exist_ok=True)
    (PROJECT / "xcshareddata" / "xcschemes").mkdir(parents=True, exist_ok=True)

    pbx = (
        "// !$*UTF8*$!\n{\n"
        "\tarchiveVersion = 1;\n"
        "\tclasses = {\n\t};\n"
        "\tobjectVersion = 56;\n"
        "\tobjects = {\n\n"
        + "\n".join(objects)
        + f"\n\t}};\n\trootObject = {project_id} /* Project object */;\n}}\n"
    )
    (PROJECT / "project.pbxproj").write_text(pbx)
    (PROJECT / "project.xcworkspace" / "contents.xcworkspacedata").write_text(
        """<?xml version="1.0" encoding="UTF-8"?>
<Workspace
   version = "1.0">
   <FileRef
      location = "self:">
   </FileRef>
</Workspace>
"""
    )
    (PROJECT / "xcshareddata" / "xcschemes" / "FlowVoice.xcscheme").write_text(
        f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1500"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{app_target}"
               BuildableName = "FlowVoice.app"
               BlueprintName = "FlowVoice"
               ReferencedContainer = "container:FlowVoice.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableReference
         BuildableIdentifier = "primary"
         BlueprintIdentifier = "{app_target}"
         BuildableName = "FlowVoice.app"
         BlueprintName = "FlowVoice"
         ReferencedContainer = "container:FlowVoice.xcodeproj">
      </BuildableReference>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableReference
         BuildableIdentifier = "primary"
         BlueprintIdentifier = "{app_target}"
         BuildableName = "FlowVoice.app"
         BlueprintName = "FlowVoice"
         ReferencedContainer = "container:FlowVoice.xcodeproj">
      </BuildableReference>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""
    )
    print(f"Wrote {PROJECT}")
    print(f"App sources: {len(app_sources)}")
    print(f"Keyboard sources: {len(keyboard_sources)}")


if __name__ == "__main__":
    main()
