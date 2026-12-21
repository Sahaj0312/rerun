"""Score both pinned native-language texts from their original printed cues."""
from pathlib import Path
import hashlib
import json
import re
import sys
import unicodedata

sources = {
    '6318': ('fr', 'b8a9edaefc5979417744ef9ed242e91ba20c559903324cb047363c688880314e'),
    '67726': ('es', '9928f6b7b7fe6cdfd770d573833b642a4911674773ee0f53304350e1f280b1ef'),
}

def normalize(text):
    return ' '.join(unicodedata.normalize('NFC', text).split())

def words(text):
    return re.findall(r'[^\W_]+', normalize(text))

def expected(text, language):
    # These editions use different typography. Read each directly, keeping
    # speakers and scene boundaries separate from the app's heuristics.
    if language == 'fr':
        text = text.split('ACTE PREMIER.', 1)[1].split('Notes [from 1890 edition]')[0]
        cue = r'^- ([^\n-]+?) *-$'
        scene = r'^Scène [^\n]*'
        act = r'^ACTE [A-ZÈ]+\.'
    else:
        text = text.split('ACTO PRIMERO', 1)[1].split('FIN DE LA COMEDIA')[0]
        cue = r'^((?:[MD]\.ª )?[A-ZÁÉÍÓÚÑÜ]+(?: [A-ZÁÉÍÓÚÑÜ]+)?|M\.ª JUANA y GUBESINDA)$'
        scene = r'^ESCENA [A-Z]+$'
        act = r'^ACTO [A-Z]+$|^FIN DEL ACTO [A-Z]+$'
    text = re.sub(act, '\n@END\n', text, flags=re.M)
    for scene_text in re.split(scene, text, flags=re.M)[1:]:
        scene_text = scene_text.split('@END')[0]
        fields = re.split(cue, scene_text, flags=re.M)
        utterances = []
        for name, speech in zip(fields[1::2], fields[2::2]):
            names = tuple(s.upper() for s in name.split(' y '))
            speech = re.sub(r'\([^()]*\)', '', speech)
            utterances.extend((names, word) for word in words(speech))
        yield utterances

def report(source, results):
    for book, (language, digest) in sources.items():
        raw = (source / (book + '.txt')).read_bytes()
        if hashlib.sha256(raw).hexdigest() != digest:
            sys.exit('Source changed. Check the edition and annotations before benchmarking.')
        if results is None:
            continue
        doc = json.loads((results / (book + '.txt.json')).read_text())
        assert doc['languageCode'] == language
        reference = list(expected(raw.decode().replace('\r\n','\n'), language))
        assert len(doc['scenes']) == len(reference) == (44 if language == 'fr' else 33)
        count, errors = 0, 0
        for number, (want, scene) in enumerate(zip(reference,doc['scenes']), 1):
            got = []
            for line in scene['lines']:
                if 'speaker' in line:
                    roles = (line['speaker'], *line.get('partners', []))
                    got.extend((roles, word) for word in words(line['text']))
            count += len(want)
            if got != want:
                errors += 1
                k = next((k for k,(a,b) in enumerate(zip(want,got)) if a!=b),min(len(want),len(got)))
                print(book,'section',number,'first difference at word',k+1, 'lengths', len(want),len(got))
        print(book, len(reference),'scenes,',count,'dialogue words,',errors,'scenes with differences')
        if errors:
            sys.exit(1)

if __name__ == '__main__':
    report(Path(sys.argv[1]), Path(sys.argv[2]) if len(sys.argv)>2 else None)
