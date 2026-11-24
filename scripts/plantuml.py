"""Install the pinned, offline PlantUML engine and its license into the bundle."""
import hashlib
from pathlib import Path
import shutil
import tarfile
import tempfile
import urllib.request


VERSION = '0.2.4'
SHA256 = '75f0d1c7cb75e18aea01211a5b20fabd7f3121289b66843ccc2cd425be510721'
URL = f'https://registry.npmjs.org/@plantuml/mcp-js/-/mcp-js-{VERSION}.tgz'


def embed_plantuml(cache: Path, resources: Path):
    archive = cache / f'plantuml-teavm-{VERSION}.tgz'
    if not archive.is_file() or hashlib.sha256(archive.read_bytes()).hexdigest() != SHA256:
        with urllib.request.urlopen(URL, timeout=45) as response:
            data = response.read()
        if hashlib.sha256(data).hexdigest() != SHA256:
            raise RuntimeError('PlantUML archive checksum mismatch')
        with tempfile.NamedTemporaryFile(dir=cache, delete=False) as output:
            output.write(data)
            temporary = Path(output.name)
        temporary.replace(archive)
    destination = resources / 'PlantUML'
    destination.mkdir(exist_ok=True)
    with tarfile.open(archive, 'r:gz') as package:
        for name in ('engine.js', 'LICENSE'):
            with package.extractfile(f'package/{name}') as source, (destination / name).open('wb') as output:
                shutil.copyfileobj(source, output)
