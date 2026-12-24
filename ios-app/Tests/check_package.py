import json
import re
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1]) as archive:
    assert archive.testzip() is None
    root = next(name for name in archive.namelist() if name.endswith("planta.json")).removesuffix("planta.json")

    guide = archive.read(root + "LEIA-ME.txt").decode("utf-8")
    assert "ARMeshClassification" in guide
    assert "cameras.json" in guide

    shots = json.loads(archive.read(root + "cameras.json"))
    assert len(shots) == 81
    assert len({shot["file"] for shot in shots}) == 81
    assert len({shot["id"] for shot in shots}) == 81
    for shot in shots:
        assert shot["id"]
        assert shot["capturedAt"]
        assert shot["pose"] is not None
        assert len(shot["cameraTransform"]) == 16
        assert shot["section"] in (1, 2)
        cal = shot["calibration"]
        assert cal is not None
        assert len(cal["intrinsics"]) == 9
        assert cal["sensorWidth"] == 50
        assert cal["sensorHeight"] == 30
        assert cal["outputWidth"] == 30
        assert cal["outputHeight"] == 50
        assert cal["clockwiseRotationDegrees"] == 90
        assert cal["tracking"] == "normal"
        assert archive.read(root + shot["file"]).startswith(b"\xff\xd8")

    assert shots[0]["pose"]["position"] == [2, 1, 3]
    assert shots[0]["pose"]["headingDegrees"] == 0
    assert shots[-1]["section"] == 2
    assert abs(shots[-1]["pose"]["headingDegrees"] - 90) < 0.001

    geometry = json.loads(archive.read(root + "geometria.json"))
    by_type = {item["type"]: item for item in geometry}
    assert "floor" in by_type
    assert "wall" in by_type
    assert "object" in by_type
    floor = by_type["floor"]
    wall = by_type["wall"]
    table = by_type["object"]
    assert len(floor["footprintXZ"]) == 4
    assert wall["axisEndpointsXZ"] == [[0, 3], [4, 3]]
    assert table["footprintXZ"][0] == [5, 2.5]

    for pdf in ["planta.pdf", "mapa_fotos.pdf"]:
        assert archive.read(root + pdf).startswith(b"%PDF")

    photo_map_pdf = archive.read(root + "mapa_fotos.pdf")
    page_count = len(re.findall(rb"/Type\s*/Page(?![a-zA-Z])", photo_map_pdf))
    assert page_count >= 22, f"Expected >= 22 pages in mapa_fotos.pdf, got {page_count}"

    print(f"Verified 81 photos across two sections, calibration, floor polygon, camera directions, wall, furniture, LEIA-ME and both PDFs (mapa_fotos.pdf={page_count} pages)")
