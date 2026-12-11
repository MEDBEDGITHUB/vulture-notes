#!/bin/bash

# Default values for architecture
DIRECTORY_ARCH="x64"  # Default directory name
BINARY_ARCH="x86_64"  # Default binary name
RPM_ARCH="x86_64"     # Default RPM architecture
BUILD_FLAVOR="production"

# Parse command-line arguments
while getopts "d:b:f:" opt; do
  case $opt in
    d) DIRECTORY_ARCH="$OPTARG" ;;  # Set the directory architecture
    b) BINARY_ARCH="$OPTARG" ;;    # Set the binary architecture
    f) BUILD_FLAVOR="$OPTARG" ;;   # Set the Flutter build flavor
    *) 
      echo "Usage: $0 [-d directory_arch] [-b binary_arch] [-f build_flavor]"
      exit 1
      ;;
  esac
done

RPM_ARCH="$DIRECTORY_ARCH"  # Set RPM architecture based on directory architecture
if [ "$RPM_ARCH" = "x64" ]; then
  RPM_ARCH="x86_64"
elif [ "$RPM_ARCH" = "arm64" ]; then
  RPM_ARCH="aarch64"
fi

# Read version from pubspec
BUTTERFLY_VERSION_REGEX="version:\s(.+)\+(.+)"
[[ $(grep -E "${BUTTERFLY_VERSION_REGEX}" pubspec.yaml) =~ ${BUTTERFLY_VERSION_REGEX} ]]
BUTTERFLY_VERSION="${BASH_REMATCH[1]}"

# Replace - with ~ to match RPM versioning
RPM_VERSION=$(echo $BUTTERFLY_VERSION | sed 's/-/~/g')
CURRENT_DIR=$(pwd)
echo "Building Vulture Notes $RPM_VERSION for $DIRECTORY_ARCH/$BINARY_ARCH ($RPM_ARCH)"

# Clean and set up build directories
rm -rf build/{BUILD,RPMS,SOURCES,SPECS,SRPMS}
mkdir -p build/{BUILD,RPMS,SOURCES,SPECS,SRPMS}

# Copy files
cp linux/rpm/vulture-notes.spec build/SPECS/vulture-notes.spec
cp -r build/linux/${DIRECTORY_ARCH}/${BUILD_FLAVOR}/release/bundle build/SOURCES/vulture-notes-$RPM_VERSION
chmod 755 build/SOURCES/vulture-notes-$RPM_VERSION/vulture-notes
cp linux/rpm/vulture-notes.desktop build/SOURCES/vulture-notes-$RPM_VERSION/vulture-notes.desktop

# Update the .spec file with the correct version without relying on line numbers.
sed -i "s/^Version:.*/Version:        $RPM_VERSION/" build/SPECS/vulture-notes.spec

# Create tarball
cd build/SOURCES/
# Fix .so files using patchelf
cd vulture-notes-$RPM_VERSION/lib
for file in *.so; do
  PATCHELF_OUTPUT=$(patchelf --print-rpath "$file")
  echo "Checking $file: $PATCHELF_OUTPUT"
  # Skip file if PATCHELF_OUTPUT does not contain CURRENT_DIR
  if [[ ! $PATCHELF_OUTPUT =~ $CURRENT_DIR ]]; then
    echo "Skipping $file"
    continue
  fi
  echo "Fixing $file"
  patchelf --set-rpath '$ORIGIN' "$file"
done
cd ../../
tar --create --file vulture-notes-$RPM_VERSION.tar.gz vulture-notes-$RPM_VERSION
cd ../../

# Build RPM
QA_RPATHS=$[ 0x0001|0x0010 ] rpmbuild -bb build/SPECS/vulture-notes.spec --define "_topdir $(pwd)/build"

# Copy the RPM to the build folder
cp build/RPMS/${RPM_ARCH}/vulture-notes-*.rpm build/vulture-notes-linux-${BINARY_ARCH}.rpm
