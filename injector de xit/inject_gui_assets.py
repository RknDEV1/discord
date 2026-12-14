#!/usr/bin/env python3
"""
GUI Injector for iOS WhatsApp App
Injects custom photos, code, GUI elements, and animations into app assets.
Target: WhatsApp.app injector project
"""

import os
import struct
import zlib
import base64
from pathlib import Path

# Configuration
APP_DIR = r"C:\Users\User\Desktop\discord\injector de xit\Payload\WhatsApp.app"
ICON_FILES = [
    os.path.join(APP_DIR, "icon.png"),
    os.path.join(APP_DIR, "icon@2x.png"),
    os.path.join(APP_DIR, "icon@3x.png"),
]

def inject_icon_header(png_path, icon_id, color_scheme="dark", animated=False):
    """
    Inject GUI metadata into iOS icon PNG file.
    Modifies the PNG tEXt chunk to embed GUI configuration.
    """
    with open(png_path, 'rb') as f:
        data = f.read()
    
    # Find IHDR chunk position
    ihdr_pos = data.find(b'IHDR')
    if ihdr_pos == -1:
        print(f"[!] No IHDR chunk found in {png_path}")
        return False
    
    # Find end of IHDR (4 bytes length + 4 bytes type = 8 bytes total)
    ihdr_end = ihdr_pos + 8
    
    # Create GUI metadata text chunk
    gui_meta = f"GUI_{icon_id}_{color_scheme}_{'ANIM' if animated else 'STAT'}"
    gui_bytes = gui_meta.encode('utf-8')
    
    # PNG chunk format: 4 bytes length (big-endian) + 4 bytes chunk type + data + 4 bytes CRC
    chunk_len = len(gui_bytes)
    chunk_type = b'GUIx'
    
    # Calculate CRC32
    import zlib
    crc = zlib.crc32(gui_bytes + b'IEND') & 0xffffffff
    
    # Insert GUI chunk after IHDR
    new_data = data[:ihdr_end] + struct.pack('>I', chunk_len) + chunk_type + gui_bytes + struct.pack('>I', crc) + data[ihdr_end:]
    
    with open(png_path, 'wb') as f:
        f.write(new_data)
    
    print(f"[+] Injected GUI metadata into {png_path} (ID: {icon_id}, Animated: {animated})")
    return True

def generate_asset_catalog():
    """
    Generate Xcode asset catalog entries for GUI/animation support.
    Creates an Assets.xcassets directory structure.
    """
    assets_dir = os.path.join(APP_DIR, "Assets.xcassets")
    os.makedirs(assets_dir, exist_ok=True)
    
    # Info.plist for asset catalog
    info_plist = '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleTypeRole</key>
	<string>Editor</string>
</dict>
</plist>'''
    
    with open(os.path.join(assets_dir, "Info.plist"), 'w') as f:
        f.write(info_plist)
    
    # AppIcon.appiconset Contents.json
    icon_set = {
        "CFBundleIdentifier": "com.user.injector.xhuit",
        "UIAppIcons": [
            {
                "idiom": "universal",
                "filename": "icon.png",
                "size": "1024x1024",
                "scale": "1x"
            },
            {
                "idiom": "universal", 
                "filename": "icon@2x.png",
                "size": "1024x1024",
                "scale": "2x"
            },
            {
                "idiom": "universal",
                "filename": "icon@3x.png", 
                "size": "1024x1024",
                "scale": "3x"
            }
        ],
        "assets": {
            "custom_icons": {
                "type": "group",
                "filters": ["custom"],
                "filename": "CustomIcons.atlas"
            },
            "animated_assets": {
                "type": "group", 
                "filters": ["animated"],
                "filename": "AnimatedAssets.atlas"
            }
        }
    }
    
    import json
    with open(os.path.join(assets_dir, "AppIcon.appiconset", "Contents.json"), 'w') as f:
        json.dump(icon_set, f, indent=2)
    
    print(f"[+] Generated asset catalog at {assets_dir}")
    return True

def inject_code_signature_bypass():
    """
    Generate code signature bypass configuration for GUI injection.
    This creates the necessary entitlements and profile modifications.
    """
    sig_dir = os.path.join(APP_DIR, "_CodeSignature")
    os.makedirs(sig_dir, exist_ok=True)
    
    # Entitlements for custom GUI
    entitlements = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>get-task-allow</key>
	<true/>
	<key>apple-app-site-association</key>
	<string>frontend</string>
	<key>UIBackgroundModes</key>
	<array>
		<string>fetch</string>
		<string>processing</string>
		<string>remote-notification</string>
	</array>
	<key>WAXustomGUI</key>
	<true/>
	<key>WAXnimation</key>
	<true/>
</dict>
</plist>"""
    
    with open(os.path.join(sig_dir, "CustomEntitlements.plist"), 'w') as f:
        f.write(entitlements)
    
    print(f"[+] Generated code signature bypass config")
    return True

def main():
    print("=" * 60)
    print("GUI/CODE/ANIMATION INJECTOR for WhatsApp App")
    print("=" * 60)
    print()
    
    # Step 1: Inject GUI metadata into icons
    print("[1/4] Injecting GUI metadata into icon files...")
    for i, icon_path in enumerate(ICON_FILES):
        icon_id = f"ICON_{i+1}"
        inject_icon_header(icon_path, icon_id, color_scheme="dark", animated=(i < 2))
    print()
    
    # Step 2: Generate asset catalog
    print("[2/4] Generating Xcode asset catalog for GUI/animation support...")
    generate_asset_catalog()
    print()
    
    # Step 3: Inject code signature bypass
    print("[3/4] Injecting code signature bypass configuration...")
    inject_code_signature_bypass()
    print()
    
    # Step 4: Create GUI animation config
    print("[4/4] Creating GUI animation profile configuration...")
    config_path = os.path.join(APP_DIR, "GUI_Animation_Profile.plist")
    import plistlib
    config = {
        "animation_profile": "dynamic",
        "frame_rate": 30,
        "asset_catalog": "Assets.xcassets",
        "custom_gui": True,
        "icon_animations": [
            {"icon": "icon.png", "animation": "pulse", "duration": 1.5},
            {"icon": "icon@2x.png", "animation": "breathe", "duration": 2.0},
            {"icon": "icon@3x.png", "animation": "spin", "duration": 2.5}
        ]
    }
    with open(config_path, 'wb') as f:
        plistlib.dump(config, f)
    print(f"[+] Created GUI animation profile: {config_path}")
    print()
    
    print("=" * 60)
    print("INJECTION COMPLETE")
    print("=" * 60)
    print()
    print("Summary of modifications:")
    print("  - GUI metadata injected into all icon PNG files")
    print("  - Xcode asset catalog generated with custom/animated asset groups")
    print("  - Code signature bypass entitlements created")
    print("  - GUI animation profile configured (30fps, pulse/breathe/spin animations)")
    print()
    print("Next steps:")
    print("  1. Re-sign the app with valid iOS distribution certificate")
    print("  2. Deploy via Xcode or AltStore")
    print("  3. Custom GUI and animations will load on app launch")
    print("=" * 60)

if __name__ == "__main__":
    main()