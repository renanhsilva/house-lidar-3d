import json
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1]) as archive:
    assert archive.testzip() is None
    root = next(name for name in archive.namelist() if name.endswith("planta.json")).removesuffix("planta.json")
    shots = json.loads(archive.read(root + "cameras.json"))
    assert len(shots) == 81
    assert len({shot["file"] for shot in shots}) == 81
    for shot in shots:
        assert archive.read(root + shot["file"]).startswith(b"\xff\xd8")
    assert shots[0]["pose"]["position"] == [2, 1, 3]
    assert shots[0]["pose"]["headingDegrees"] == 0
    assert shots[-1]["section"] == 2
    assert abs(shots[-1]["pose"]["headingDegrees"] - 90) < 0.001
    wall, table = json.loads(archive.read(root + "geometria.json"))
    assert wall["axisEndpointsXZ"] == [[0, 3], [4, 3]]
    assert table["footprintXZ"][0] == [5, 2.5]
    for pdf in ["planta.pdf", "mapa_fotos.pdf"]:
        assert archive.read(root + pdf).startswith(b"%PDF")
    print("Verified 81 photos across two sections, camera directions, wall, furniture and both PDFs")
