"""Build India's local network picker from a reviewed Reclaim systems response."""
import json
import sys
from pathlib import Path
from urllib.parse import urlsplit

# Common names are search hints, never keys for live data matching.
ALIASES = {
    'kolkata': 'কলকাতা কলকাতা বাস Calcutta कोलकाता',
    'wbtc': 'পশ্চিমবঙ্গ কলকাতা West Bengal Kolkata',
    'bengaluru': 'ಬೆಂಗಳೂರು Bangalore बेंगलुरु',
    'delhi': 'दिल्ली नई दिल्ली New Delhi डीटीसी',
    'mapsv2': 'சென்னை Madras चेन्नई',
    'mumbai': 'मुंबई मुम्बई Bombay Thane',
    'pune': 'पुणे पूना Poona',
    'amts': 'અમદાવાદ ગાંધીનગર अहमदाबाद',
    'tricity': 'चंडीगढ़ ਚੰਡੀਗੜ੍ਹ',
    'apsrtc': 'ఆంధ్ర ప్రదేశ్ ఆంధ్రప్రదేశ్',
    'tgsrtc': 'తెలంగాణ హైదరాబాద్ Hyderabad',
    'hr': 'हरियाणा',
    'kerala': 'കേരളം',
    'mprtc': 'मध्य प्रदेश Madhya Pradesh',
    'osrtc': 'ଓଡ଼ିଶା Orissa',
    'rjrtc': 'राजस्थान',
    'upsrtc': 'उत्तर प्रदेश',
    'gsrtc': 'ગુજરાત',
    'hyderabad': 'హైదరాబాద్ हैदराबाद',
    'tnstc': 'தமிழ்நாடு',
    'ksrtc': 'ಕರ್ನಾಟಕ',
    'kochi': 'കൊച്ചി Cochin',
    'thiruvananthapuram': 'തിരുവനന്തപുരം Trivandrum',
    'patna': 'पटना', 'lucknow': 'लखनऊ', 'jaipur': 'जयपुर', 'varanasi': 'वाराणसी बनारस Banaras',
    'guwahati': 'গুৱাহাটী', 'nagpur': 'नागपूर', 'goa': 'गोवा', 'mangaluru': 'ಮಂಗಳೂರು Mangalore',
}
PRIORITY = ['kolkata', 'wbtc', 'bengaluru', 'delhi', 'mapsv2', 'mumbai', 'pune', 'amts', 'tricity']
FLAGS = ('live_buses', 'live_arrivals', 'timetable_tools')


def index(rows):
    seen, output = set(), []
    for item in rows:
        key = item['id']
        if not all(isinstance(item[field], bool) for field in FLAGS):
            raise ValueError(key)
        if not (item['live_buses'] or item['timetable_tools']):
            continue
        url = urlsplit(item['map'])
        if (not key or key in seen or not item['name'] or url.scheme != 'https'
                or url.netloc not in ('maps.reclaim.city', 'mtc.reclaimchennai.city') or url.query or url.fragment):
            raise ValueError(key)
        seen.add(key)
        entry = {field: item[field] for field in ('id', 'name', 'state', 'map', *FLAGS)}
        if key in ALIASES:
            entry['aliases'] = ALIASES[key]
        output.append(entry)

    def order(row):
        key = row['id']
        return (PRIORITY.index(key) if key in PRIORITY else len(PRIORITY), not row['live_buses'], key)

    return sorted(output, key=order)


if __name__ == '__main__':
    systems = index(json.loads(Path(sys.argv[1]).read_text(encoding='utf-8'))['systems'])
    target = Path(__file__).resolve().parents[1] / 'app/assets/india_transit.json'
    target.write_text(json.dumps(systems, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    print(len(systems), 'networks,', sum(r['live_buses'] for r in systems), 'with GPS,',
          sum(r['live_arrivals'] for r in systems), 'with predictions')
