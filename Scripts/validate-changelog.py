"""Check the bundled iOS release notes against the generated Info.plist."""
import datetime
import json
import os
from pathlib import Path
import plistlib
import sys


def validate():
    app = Path(__file__).resolve().parent.parent / 'App'
    info = plistlib.loads((app / 'Info.plist').read_bytes())
    entries = json.loads((app / 'changelog.json').read_text(encoding='utf-8'))
    names, versions = set(), {}
    for entry in entries:
        code, name = entry['versionCode'], entry['versionName']
        if type(code) is not int or not name.strip() or code in versions or name in names:
            raise ValueError(f'重复或无效版本 {name} ({code})')
        versions[code] = name
        names.add(name)
        datetime.date.fromisoformat(entry['date'])
        if not entry['changes'] or any(change['type'] not in ('add', 'fix', 'improve')
                                       or not change['content'].strip() for change in entry['changes']):
            raise ValueError(f'{name} 的更新内容无效')
    if versions.get(int(info['CFBundleVersion'])) != info['CFBundleShortVersionString']:
        raise ValueError('当前版本缺少匹配的更新日志')


if __name__ == '__main__':
    try:
        validate()
    except (OSError, ValueError, TypeError, AttributeError, KeyError) as error:
        warning = os.environ.get('CONFIGURATION') == 'Debug'
        print(('warning: ' if warning else 'error: ') + str(error))
        sys.exit(0 if warning else 1)
