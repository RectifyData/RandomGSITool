#!/bin/bash

INPUT_DIR="$1"
ROM_TYPE="$2"
BASE_DIR="Temp/system"
SUPPORTED_VERSIONS=(12 12.1 13 14 15 16)

usage() {
  echo "Usage: $0 [base_directory] [rom_type]"
  echo ""
  echo "Parameters:"
  echo "  base_directory  - Path to the base ROM directory"
  echo "  rom_type  - Type of rom"
  echo ""
  echo "Example:"
  echo "  sudo bash $0 system Pixel"
  echo ""
}

supported_roms() {
    echo "Available ROMs:"
    echo ""
    for version in "${SUPPORTED_VERSIONS[@]}"; do
        rom_dir="ROMsPatches/$version"
        if [ -d "$rom_dir" ]; then
            names=$(find "$rom_dir" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null | sort)
            filtered=$(echo "$names" | grep -vxF -f <(printf '%s\n' "${SUPPORTED_VERSIONS[@]}"))
            if [ -n "$filtered" ]; then
                echo "Android $version:"
                echo "$filtered" | sed 's|^|  - |'
                echo ""
            fi
        fi
    done
}

run_patch() {
  local script="$1"
  echo "Running $script"
  if ! bash "$script" "$BASE_DIR"; then
    echo "Error: $script failed"
    exit 1
  fi
}

if [ -z "$ROM_TYPE" ]; then
  usage
  supported_roms
  exit 0
fi

if [ ! -d Patches ] || [ ! -d ROMsPatches ] || [ ! -d Tools ]; then
  echo "Error: run this script from the root of the RandomGSITool repository"
  exit 1
fi

if [ ! -d "$INPUT_DIR" ]; then
  echo "Error: Directory $INPUT_DIR does not exist"
  exit 1
fi

# Validate the SDK and ROM type before copying anything.
SDK_VERSION=$(grep -m1 "ro.build.version.sdk" "$INPUT_DIR/system/build.prop" 2>/dev/null | cut -d '=' -f2 | tr -dc '0-9')

if [ -z "$SDK_VERSION" ] || ! [[ "$SDK_VERSION" =~ ^[0-9]+$ ]]; then
  echo "Error: Unable to read SDK version from '$INPUT_DIR/system/build.prop'."
  exit 1
fi

case "$SDK_VERSION" in
  31) android_version="12" ;;
  32) android_version="12.1" ;;
  33) android_version="13" ;;
  34) android_version="14" ;;
  35) android_version="15" ;;
  36) android_version="16" ;;
  *)
    echo "Error: Unsupported SDK version $SDK_VERSION"
    exit 1
    ;;
esac

echo "Android Version: $android_version (SDK $SDK_VERSION)"

if [ ! -d "Patches/$android_version" ]; then
  echo "Error: Android version $android_version unsupported"
  exit 1
fi

if [ ! -d "ROMsPatches/$android_version/$ROM_TYPE" ]; then
  echo "Error: ROM $ROM_TYPE for Android $android_version unsupported"
  supported_roms
  exit 1
fi

APEX_TAR="Patches/apex/$android_version.tar.xz"
if [ ! -f "$APEX_TAR" ]; then
  echo "Error: missing APEX archive $APEX_TAR"
  exit 1
fi

rm -rf "$BASE_DIR"
mkdir -p "$BASE_DIR"
echo "Copying to temp directory"
cp -r "$INPUT_DIR/." "$BASE_DIR/" || { echo "Error: copy failed"; exit 1; }

echo "Patching started..."
run_patch "Patches/$android_version/make.sh"
run_patch "Patches/common/make.sh"
run_patch "ROMsPatches/$android_version/$ROM_TYPE/make.sh"

mkdir -p "$BASE_DIR/system/apex"
if ! tar -xf "$APEX_TAR" -C "$BASE_DIR/system/apex"; then
  echo "Error: failed to extract $APEX_TAR"
  exit 1
fi

if [ -n "$(ls -A "$BASE_DIR/vendor" 2>/dev/null)" ]; then
  if ! Tools/vendoroverlay/addvo.sh "$BASE_DIR"; then
    echo "Error: vendor overlay failed"
    exit 1
  fi
  rm -rf "$BASE_DIR/vendor/"*
fi

# Rewrite the display id. Only anchored keys are matched, and a missing key
# is reported instead of letting an empty pattern hit every line.
BUILD_PROP="$BASE_DIR/system/build.prop"
displayid=""
for key in ro.build.display.id ro.system.build.id ro.build.id; do
  if grep -q "^$key=" "$BUILD_PROP"; then
    displayid="$key"
    break
  fi
done

if [ -n "$displayid" ]; then
  key_re="${displayid//./\\.}"
  sed -i "s|^${key_re}=.*|${displayid}=Builded.by.defnotegor.Using.FoxetGSITool|" "$BUILD_PROP"
else
  echo "Warning: no display id property found in $BUILD_PROP; leaving it unchanged"
fi

current_date=$(date +"%Y-%m-%d")
output_name="$ROM_TYPE-AB-$android_version-$current_date-FoxetGSI.img"

echo "Create $output_name"
rm -rf "Output"
mkdir -p "Output"
if ! Tools/mkimage/mkimage.sh "$BASE_DIR" "Output/$output_name"; then
  echo "Error: image creation failed"
  exit 1
fi

echo "Done: Output/$output_name"
