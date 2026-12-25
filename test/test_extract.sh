## --- Tests: extract.sh ---

_test_repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"
source "$_test_repo_dir/extract.sh"

test_extract_missing_file_fails() {
    (
        cd "$(mktemp -d)" || exit 1
        assert_failure "extract d'un fichier inexistant échoue" -- extract "nope.tar.gz"
    )
}

test_extract_unknown_extension_fails() {
    (
        local tmp
        tmp=$(mktemp -d)
        cd "$tmp" || exit 1
        : > "weird.foo"
        assert_failure "extract d'une extension non reconnue échoue" -- extract "weird.foo"
    )
}

test_extract_tar_single_root_direct() {
    (
        local work archive
        work=$(mktemp -d)
        cd "$work" || exit 1
        mkdir -p src/onlydir
        echo hello > src/onlydir/file.txt
        (cd src && tar -cf ../archive.tar onlydir)
        archive="$work/archive.tar"
        mkdir extractdir && cd extractdir || exit 1
        extract "$archive" >/dev/null
        assert_success "racine unique: extrait directement sans dossier proposé" -- test -f "onlydir/file.txt"
    )
}

test_extract_tar_tarbomb_prompt_accepted() {
    (
        local work archive
        work=$(mktemp -d)
        cd "$work" || exit 1
        mkdir -p src
        echo a > src/file1.txt
        echo b > src/file2.txt
        (cd src && tar -cf ../bomb.tar file1.txt file2.txt)
        archive="$work/bomb.tar"
        mkdir extractdir && cd extractdir || exit 1
        printf 'y\n' | extract "$archive" >/dev/null
        assert_success "tarbomb accepté: dossier 'bomb/' créé" -- test -f "bomb/file1.txt"
    )
}

test_extract_tar_tarbomb_prompt_declined() {
    (
        local work archive
        work=$(mktemp -d)
        cd "$work" || exit 1
        mkdir -p src
        echo a > src/file1.txt
        echo b > src/file2.txt
        (cd src && tar -cf ../bomb.tar file1.txt file2.txt)
        archive="$work/bomb.tar"
        mkdir extractdir && cd extractdir || exit 1
        printf 'n\n' | extract "$archive" >/dev/null
        assert_success "tarbomb refusé: extraction à plat dans le dossier courant" -- test -f "file1.txt"
    )
}

test_extract_with_dest_skips_tarbomb_prompt() {
    (
        local work archive
        work=$(mktemp -d)
        cd "$work" || exit 1
        mkdir -p src
        echo a > src/file1.txt
        echo b > src/file2.txt
        (cd src && tar -cf ../bomb.tar file1.txt file2.txt)
        archive="$work/bomb.tar"
        mkdir extractdir && cd extractdir || exit 1
        extract "$archive" "out" >/dev/null
        assert_success "dest fourni: pas de prompt, extraction dans dest" -- test -f "out/file1.txt"
    )
}

test_extract_zip_single_root() {
    (
        local work archive
        work=$(mktemp -d)
        cd "$work" || exit 1
        mkdir -p src/onlydir
        echo hello > src/onlydir/file.txt
        (cd src && python3 -c "
import zipfile
zf = zipfile.ZipFile('../archive.zip', 'w')
zf.write('onlydir/file.txt')
zf.close()
")
        archive="$work/archive.zip"
        mkdir extractdir && cd extractdir || exit 1
        extract "$archive" >/dev/null
        assert_success "zip racine unique: extrait directement" -- test -f "onlydir/file.txt"
    )
}

test_extract_missing_binary_reports_which_one() {
    (
        cd "$(mktemp -d)" || exit 1
        : > "archive.7z"
        local out
        out=$(extract "archive.7z" 2>&1)
        assert_match "7z" "$out" "extract .7z sans binaire mentionne '7z'"
    )
}

test_extract_success_message() {
    (
        local work archive
        work=$(mktemp -d)
        cd "$work" || exit 1
        echo hi > file.txt
        tar -cf archive.tar file.txt
        mkdir extractdir && cd extractdir || exit 1
        local out
        out=$(extract "$work/archive.tar")
        assert_match "archive.tar.*→" "$out" "extract affiche 'archive → destination' en cas de succès"
    )
}

test_compress_tar_gz_roundtrip() {
    (
        local work
        work=$(mktemp -d)
        cd "$work" || exit 1
        mkdir data
        echo payload > data/f.txt
        compress out.tar.gz data >/dev/null
        assert_success "compress crée l'archive tar.gz" -- test -f "out.tar.gz"
        mkdir check && cd check || exit 1
        tar -xzf ../out.tar.gz
        assert_success "compress: contenu restauré au round-trip" -- test -f "data/f.txt"
    )
}

test_compress_unknown_extension_fails() {
    (
        cd "$(mktemp -d)" || exit 1
        : > "f.txt"
        assert_failure "compress vers extension inconnue échoue" -- compress "out.weird" "f.txt"
    )
}

test_compress_missing_dest_fails() {
    assert_failure "compress sans fichiers échoue" -- compress "out.tar.gz"
}

## Archives de chaque format contenant "é'\"$x.txt" (nouveau), à extraire là où il existe déjà.
test_extract_asks_before_replacing_every_format() {
    (
        local work fmt nom langue
        nom="é \$x.txt"
        work=$(mktemp -d)
        cd "$work" || exit 1
        mkdir src
        echo nouveau > "src/$nom"
        for fmt in tar tar.gz tar.bz2 tar.xz tar.zst zip 7z; do
            case "$fmt" in
                tar.zst) command -v zstd >/dev/null 2>&1 || continue ;;
                7z)      command -v 7z >/dev/null 2>&1 || continue ;;
                zip)     command -v unzip >/dev/null 2>&1 && command -v zip >/dev/null 2>&1 || continue ;;
            esac
            (cd src && compress "../a.$fmt" "$nom" >/dev/null)
            mkdir "ici.$fmt"
            echo original > "ici.$fmt/$nom"
            ## tar affiche les accents en octal si la langue est "C" : cas le plus difficile. unzip, lui,
            ## extrait alors sous un autre nom ("#U00e9"), donc sans rien remplacer.
            langue=C
            [ "$fmt" = zip ] && langue="${LC_ALL:-${LANG:-C.UTF-8}}"
            assert_match "seraient remplacés" "$(cd "ici.$fmt" && printf 'n\n' | LC_ALL="$langue" extract "../a.$fmt" 2>&1)" "$fmt: prévient avant de remplacer (accents compris)"
            assert_eq original "$(cat "ici.$fmt/$nom")" "$fmt: refus = fichier intact"
            (cd "ici.$fmt" && extract "../a.$fmt" . </dev/null >/dev/null 2>&1)
            assert_eq original "$(cat "ici.$fmt/$nom")" "$fmt: pas de réponse possible = fichier intact"
            (cd "ici.$fmt" && printf '\n' | extract "../a.$fmt" >/dev/null 2>&1)
            assert_eq nouveau "$(cat "ici.$fmt/$nom")" "$fmt: accord = fichier remplacé"
        done
    )
}

test_extract_single_file_formats() {
    (
        local fmt
        cd "$(mktemp -d)" || exit 1
        mkdir loin sortie
        for fmt in gz bz2 xz; do
            echo nouveau > "loin/f$fmt"
            compress "loin/f$fmt.$fmt" "loin/f$fmt" >/dev/null
            echo original > "loin/f$fmt"
            printf 'n\n' | extract "loin/f$fmt.$fmt" >/dev/null 2>&1
            assert_eq original "$(cat "loin/f$fmt")" ".$fmt: refus = fichier intact, à côté de l'archive"
            printf '\n' | extract "loin/f$fmt.$fmt" >/dev/null 2>&1
            assert_eq nouveau "$(cat "loin/f$fmt")" ".$fmt: accord = fichier remplacé"
            extract "loin/f$fmt.$fmt" sortie >/dev/null 2>&1
            assert_eq nouveau "$(cat "sortie/f$fmt")" ".$fmt: destination donnée"
        done
    )
}

test_extract_odd_names_and_merge() {
    (
        cd "$(mktemp -d)" || exit 1
        mkdir -p d/sous e
        echo a > d/a; echo b > d/sous/b
        tar -cf ok.tar d
        cp ok.tar ./-t.tar; cp ok.tar "hote:x.tar"; cp ok.tar "@x.tar"
        rm d/a
        local n
        for n in -t.tar hote:x.tar @x.tar; do
            assert_success "archive nommée '$n' extraite" -- extract "$n" "e/${n%.tar}"
        done
        assert_success "e/ rempli" -- test -f "e/hote:x/d/a"
        mkdir neuf && cd neuf || exit 1
        mkdir d && echo garde > d/a_moi
        extract ../ok.tar </dev/null >/dev/null
        assert_success "dossier existant sans fichier commun: complété sans question" -- test -f d/sous/b
        assert_eq garde "$(cat d/a_moi)" "le reste du dossier est conservé"
    )
}

test_extract_symlinked_folder_not_replaced_silently() {
    (
        cd "$(mktemp -d)" || exit 1
        mkdir src src/data ailleurs ici
        echo x > src/data/f
        (cd src && tar -cf ../a.tar data)
        ln -s ../ailleurs ici/data
        (cd ici && extract ../a.tar </dev/null >/dev/null 2>&1)
        assert_success "lien vers un dossier: gardé sans accord" -- test -L ici/data
    )
}

test_compress_existing_archive_asks_first() {
    (
        cd "$(mktemp -d)" || exit 1
        local fmt avant
        echo neuf > f
        for fmt in tar.gz tar gz bz2 xz zip 7z; do
            case "$fmt" in zip|7z) command -v "$fmt" >/dev/null 2>&1 || continue ;; esac
            echo vieux > g
            compress "a.$fmt" g </dev/null >/dev/null 2>&1
            assert_success "compress .$fmt: pas de question pour une nouvelle archive" -- test -s "a.$fmt"
            avant=$(cksum < "a.$fmt")
            compress "a.$fmt" f </dev/null >/dev/null 2>&1
            assert_eq "1 $avant" "$? $(cksum < "a.$fmt")" "compress .$fmt: archive existante intacte sans réponse possible"
            echo n | compress "a.$fmt" f >/dev/null 2>&1
            assert_eq "$avant" "$(cksum < "a.$fmt")" "compress .$fmt: archive existante intacte si on refuse"
            (set -o noclobber; echo | compress "a.$fmt" f >/dev/null 2>&1)
            assert_not_match "^$avant\$" "$(cksum < "a.$fmt")" "compress .$fmt: Entrée = oui"
        done
    )
}
