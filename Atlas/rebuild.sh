#!/bin/sh
# Rebuild the runtime mesh and joint metadata from the dated source releases.
set -eu
cd "$(dirname "$0")"
mkdir -p sources ../Resources
base=https://dbarchive.biosciencedbc.jp/data/bodyparts3d
fetch() {
    if [ ! -f "sources/$2" ]; then
        curl --fail --location --retry 3 --output "sources/$2.part" "$base/$1/$2"
        mv "sources/$2.part" "sources/$2"
    fi
}
fetch 20130619 partof_element_parts.txt
fetch 20130619 partof_BP3D_4.0_obj_99.zip
fetch 20130619 isa_BP3D_4.0_obj_99.zip
fetch 20110915 BodyParts3D_3.0_obj_99.zip
mkdir -p sources/OpenEar
for bone in Malleus Incus Stapes; do
    dest="sources/OpenEar/$bone.ply"
    if [ ! -f "$dest" ]; then
        curl --fail --location --retry 3 --output "$dest.part" \
            "https://zenodo.org/records/4362584/files/$bone.ply?download=1"
        mv "$dest.part" "$dest"
    fi
done
(
    cd sources
    # The manifest supplies all member paths, including the two extra archives.
    extract_members() {
        awk -v src="$1" -v prefix="$2" -F '\t' '$2==src {print prefix "/" $3 ".obj"}' ../manifest.tsv |
           xargs -n 900 unzip -oq "$2.zip"
    }
    extract_members '4.0 PART-OF' partof_BP3D_4.0_obj_99
    extract_members '4.0 IS-A' isa_BP3D_4.0_obj_99
    extract_members 3.0 BodyParts3D_3.0_obj_99
    shasum -a 256 -c ../SOURCES.sha256
)
rustc --edition 2021 -D warnings -O pack.rs -o sources/pack
sources/pack sources sources sources/mesh.bin > sources/groups.txt
shasum -a 256 -c - <<'HASHES'
38225c726f796b92cee01218964d336bf46f13dfe1ac4f04c1b10d815cc0c911  sources/mesh.bin
6b74b021fda0c3ff1cbe63f513619ed3c197d47d6aa3f609c0437727402b2bed  sources/parts.json
HASHES
mv sources/mesh.bin ../Resources/mesh.bin
mv sources/parts.json ../Resources/parts.json
mv sources/groups.txt groups.txt
