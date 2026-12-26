"""Create a small, local discovery index. Input is MobilityData feeds_v2.csv.

Only public credential-free feeds with explicit CC0 or CC BY 4.0 metadata
are considered. No operator requests are made by this script. Review changes
and attribution before shipping. A directory entry isn't a live availability test.
"""
import csv
import json
import re
import sys
from pathlib import Path
from urllib.parse import urlsplit


def eligible(row):
    url = urlsplit(row['urls.direct_download'])
    return (row['status'] == 'active' and row['data_type'] == 'gtfs_rt'
            and row['urls.authentication_type'] == '0'
            and url.scheme == 'https' and url.netloc == url.hostname and not url.query and not url.fragment
            and re.fullmatch(r'[a-z0-9][a-z0-9.-]*\.[a-z]{2,}', url.hostname)
            and re.fullmatch(r'/[A-Za-z0-9/_.-]+', url.path)
            and not re.search(r'(?i)(token|secret|apikey|[a-z0-9]{25})',url.path)
            and re.fullmatch(r'https://creativecommons.org/(licenses/by/4\.0|publicdomain/zero/1\.0)/(deed\.ja)?',
                             row['urls.license']))


def directory(rows, reserved):
    items = []
    for row in rows:
        url = row['urls.direct_download']
        if url in reserved or 'vp' not in row['entity_type'].split('|') or not eligible(row):
            continue
        reserved.add(url)
        loc = [row['location.'+k] for k in ('municipality','subdivision_name','country_code')]
        item = dict(title=row['provider'],detail=' · '.join(dict.fromkeys(filter(None,loc))) or urlsplit(url).hostname,
                    positions=url,credit=row['provider'],license=row['urls.license'],
                    source='https://mobilitydatabase.org/feeds/'+row['id'],directory=True)
        if 'tu' in row['entity_type'].split('|'):
            item['updates']=url
        items.append(item)
    return sorted(items,key=lambda entry:entry['title'])


if __name__ == '__main__':
    folder = Path(__file__).resolve().parents[1]/'app/assets'
    reviewed = json.loads((folder/'live_networks.json').read_text())
    with open(sys.argv[1],encoding='utf-8-sig',newline='') as fp:
        data = directory(csv.DictReader(fp), {n['positions'] for n in reviewed})
    (folder/'open_networks.json').write_text(json.dumps(data,ensure_ascii=False,indent=2)+'\n')
    print(len(data),'additional public sources')
