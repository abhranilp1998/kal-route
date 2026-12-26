"""Extract the ODbL water barriers used to screen approximate walks."""
import json
from pathlib import Path
from urllib.request import urlopen

source = 'https://arkodeepg.github.io/calcutta-transport/data/network.json'
with urlopen(source, timeout=25) as response:
    network = json.load(response)
subset = {key: network[key] for key in ('rv', 'wc', 'wb')}
subset['source'] = source
subset['built'] = network['meta']['built']
subset['attribution'] = 'Calcutta Transport and © OpenStreetMap contributors · ODbL 1.0'
if not all(subset.values()):
    raise ValueError('Missing water data')
target = Path(__file__).resolve().parents[1] / 'app/assets/kolkata_water.json'
target.write_text(json.dumps(subset, ensure_ascii=False, separators=(',', ':')) + '\n')
