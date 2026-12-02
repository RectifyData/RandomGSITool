#!/bin/bash

ROM_LINK="$1"
ROM_TYPE="$2"
EXTRACTOR_DIR="Tools/Firmware_extractor"
EXTRACTOR_REPO="https://github.com/FoxetGSI/Firmware_extractor.git"
EXTRACTOR="$EXTRACTOR_DIR/extractor.sh"
SUPPORTED_VERSIONS=(12 12.1 13 14 15 16)
partitions="vendor system system_ext product optics prism mi_ext my_bigball my_engineering my_manifest my_region my_carrier my_heytap my_product my_stock"

usage() {
  echo "Usage: $0 [rom_link] [rom_type]"
  echo ""
  echo "Parameters:"
  echo "  rom_link  - Link to the base ROM"
  echo "  rom_type  - Type of rom"
  echo ""
  echo "Example:"
  echo "  sudo bash $0 https://dl.google.com/dl/android/aosp/redfin-tq3a.230901.001.c2-factory-ca20bd02.zip Pixel"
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

# Validate arguments before doing any network or disk work.
if [ -z "$ROM_TYPE" ]; then
  usage
  supported_roms
  exit 0
fi

if [ ! -d Tools ] || [ ! -d Patches ] || [ ! -d ROMsPatches ]; then
  echo "Error: run this script from the root of the RandomGSITool repository"
  exit 1
fi

# Firmware extractor. An empty directory (e.g. from a git checkout that lost
# its submodule) is treated as "not cloned yet" rather than an existing repo.
if [ -d "$EXTRACTOR_DIR/.git" ]; then
    echo "Updating Firmware_extractor..."
    git -C "$EXTRACTOR_DIR" fetch -q origin || { echo "Error: could not fetch Firmware_extractor"; exit 1; }
    git -C "$EXTRACTOR_DIR" remote set-head origin -a >/dev/null 2>&1
    git -C "$EXTRACTOR_DIR" reset -q --hard origin/HEAD || { echo "Error: could not reset Firmware_extractor"; exit 1; }
    git -C "$EXTRACTOR_DIR" submodule update -q --init --recursive
else
    if [ -n "$(ls -A "$EXTRACTOR_DIR" 2>/dev/null)" ]; then
        echo "Error: $EXTRACTOR_DIR exists but is not a git checkout. Remove it and rerun."
        exit 1
    fi
    echo "Cloning Firmware_extractor..."
    git clone -q --recurse-submodules "$EXTRACTOR_REPO" "$EXTRACTOR_DIR" || { echo "Error: clone failed"; exit 1; }
fi

if [ ! -f "$EXTRACTOR" ]; then
    echo "Error: $EXTRACTOR not found"
    exit 1
fi

rm -rf DownloadedROMs
rm -rf UnpackedROMs

mkdir -p DownloadedROMs
mkdir -p UnpackedROMs

if [ -f "$ROM_LINK" ]; then
    "$EXTRACTOR" "$ROM_LINK" "UnpackedROMs/" || { echo "Error: extraction failed"; exit 1; }
else
    wget -P "DownloadedROMs/" "$ROM_LINK" || { echo "Error: download failed"; exit 1; }
    downloaded=(DownloadedROMs/*)
    "$EXTRACTOR" "${downloaded[@]}" "UnpackedROMs/" || { echo "Error: extraction failed"; exit 1; }
fi

for partition in $partitions; do
    img="UnpackedROMs/$partition.img"
    [ -f "$img" ] || continue

    echo "Unpacking file: $img"
    mkdir -p "UnpackedROMs/temp_mount"
    mkdir -p "UnpackedROMs/$partition"

    fs_type=$(blkid -o value -s TYPE "$img" 2>/dev/null)
    if [[ "$fs_type" == "ext2" || "$fs_type" == "ext4" ]]; then
        sudo mount -o loop,ro -t ext4 "$img" "UnpackedROMs/temp_mount" || { echo "Error: failed to mount $img"; exit 1; }
    else
        sudo mount "$img" "UnpackedROMs/temp_mount" || { echo "Error: failed to mount $img"; exit 1; }
    fi

    cp -r "UnpackedROMs/temp_mount/." "UnpackedROMs/$partition/"
    copy_status=$?
    sudo umount -R "UnpackedROMs/temp_mount"
    if [ $copy_status -ne 0 ]; then
        echo "Error: copying $partition failed"
        exit 1
    fi
done

# Place every unpacked partition under UnpackedROMs/system, replacing any
# copy already present there. Partitions that were not inside system before
# are added at the system root, where Patches/common/make.sh looks for them.
for partition in $partitions; do
    [ "$partition" = "system" ] && continue
    [ -d "UnpackedROMs/$partition" ] || continue

    dest="UnpackedROMs/system"
    if [ -d "UnpackedROMs/system/system/$partition" ] && [ ! -L "UnpackedROMs/system/system/$partition" ]; then
        dest="UnpackedROMs/system/system"
    fi

    echo "Moving $partition into $dest"
    rm -rf "${dest:?}/$partition"
    mv "UnpackedROMs/$partition" "$dest/" || { echo "Error: could not move $partition"; exit 1; }
done

sudo bash FoxetGSITool.sh "UnpackedROMs/system" "$ROM_TYPE" || { echo "Error: FoxetGSITool failed"; exit 1; }
