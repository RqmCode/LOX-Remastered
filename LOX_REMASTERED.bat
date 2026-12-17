@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "LOX_SELF=%~f0"
set "LOX_DROP=%~f1"
:lox_start
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -Command "try { $body = [IO.File]::ReadAllText($env:LOX_SELF) -split '(?m)^# LOX-POWERSHELL\r?$',2; & ([scriptblock]::Create($body[1])) } catch { Write-Host $_.Exception.Message -ForegroundColor Red; exit 1 }"
if "%errorlevel%"=="42" goto lox_start
if errorlevel 1 (
    echo LOX: Check that Windows PowerShell 5.1 is available.
    pause
    exit /b 1
)
exit /b 0
# LOX-POWERSHELL
$ErrorActionPreference = 'Stop'
if ([Console]::IsOutputRedirected) { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) }
if ([Console]::IsInputRedirected) { [Console]::InputEncoding = [Text.UTF8Encoding]::new($false) }
$toolDir = [IO.Path]::GetDirectoryName($env:LOX_SELF)
$defaultRoot = [IO.Path]::Combine($env:USERPROFILE, 'Zomboid')
$root = $defaultRoot
$manualRoot = $null
$loxVersion = '2.0.0'
$releaseKey = 'utXF4Vvgo2lK6gZBwYc8LWTyXNrhPvlWGuy98PscnRbmY4DA6gPBWGIVYR9dNVg9GiPuWQJBsBaGYxQKjbNdwxut3/KvlqvDnFq7/OehXlEUXmk4Bd22ep0UD/G+Vuz6DdfFPAxV+KuVAPaHsxzO3vWjinx6iIVoIXYiyV0mCTecOQXCAdrOsBKLTkfnfq3oL25XzbEgBMV02RY60YxqTrJZWVczLrdL9StdPZFGhudvjhItohBUOTtrp3Y8s1XyenXWpWHQlIo65gF4vi1Xw3KfMsuvYz+GapTJaOT9ZBPKyvT2//Zs9wHzCOyb8QH2bG/gBCP8Z/DaHe9QvwfobcRkvaRE7STWEQHm38mSbkSB4y7LNUjOXL2nxgLJLqxHFygJnQw3vWar9WLKMA8s0brSWbhlSldahjIQPy536+dtii49MOoM3uOYrt9zKml6SMoXmXTD2OO93Sj8sGuqPVFhIHdn6wWNBbeBrNPSD9VwJzbxPtdmBO32xMl4KBCN'

# Источник обновлений фиксирован. Сначала проверяется подпись описания выпуска,
# затем SHA-256 файла из конкретного коммита. ZIP не может задать адрес обновления.
function Get-ReleaseBytes([string]$resource, [int]$limit) {
    $url = 'https://raw.githubusercontent.com/RqmCode/LOX-Remastered/' + $resource
    $request = [Net.HttpWebRequest]::Create($url)
    $request.AllowAutoRedirect = $false
    $request.Timeout = 4000
    $request.ReadWriteTimeout = 4000
    $request.UserAgent = "LOX-Remastered/$loxVersion"
    $response = $request.GetResponse()
    try {
        if ([int]$response.StatusCode -ne 200 -or $response.ContentLength -gt $limit) { throw 'HTTP' }
        $inputStream = $response.GetResponseStream()
        $buffer = [byte[]]::new(8192)
        $result = [IO.MemoryStream]::new()
        try {
            while (($read = $inputStream.Read($buffer,0,$buffer.Length)) -gt 0) {
                if ($result.Length + $read -gt $limit) { throw 'Размер' }
                $result.Write($buffer,0,$read)
            }
            return ,$result.ToArray()
        } finally { $result.Dispose(); $inputStream.Dispose() }
    } finally { $response.Dispose() }
}

function Update-Lox {
    $status = 'Сеть недоступна. Работаю локально.'
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $json = [Text.Encoding]::UTF8.GetString((Get-ReleaseBytes 'main/release.json' 4096))
        $status = 'Описание обновления не прошло проверку. Текущая версия сохранена.'
        $meta = ConvertFrom-Json -InputObject $json
        $version = [string]$meta.version
        $commit = [string]$meta.commit
        $hash = [string]$meta.sha256
        if ($version -cnotmatch '\A\d{1,5}\.\d{1,5}\.\d{1,5}\z' -or
            $commit -cnotmatch '\A[0-9a-f]{40}\z' -or $hash -cnotmatch '\A[A-F0-9]{64}\z') { return $status }
        $signed = [Text.Encoding]::ASCII.GetBytes("LOX-Remastered/$version/$commit/$hash")
        $rsa = [Security.Cryptography.RSACng]::new()
        try {
            $public = [Security.Cryptography.RSAParameters]::new()
            $public.Modulus = [Convert]::FromBase64String($releaseKey)
            $public.Exponent = [byte[]](1,0,1)
            $rsa.ImportParameters($public)
            if (!$rsa.VerifyData($signed,[Convert]::FromBase64String($meta.signature),
                [Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)) {
                return $status
            }
        } finally { $rsa.Dispose() }
        if ([version]$version -le [version]$loxVersion) { return 'Обновлений нет' }
        $status = 'Обновление не загружено. Повторю при следующем запуске.'
        $bytes = Get-ReleaseBytes "$commit/LOX_REMASTERED.bat" 2097152
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $actual = [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','') }
        finally { $sha.Dispose() }
        if ($actual -cne $hash) { return 'Хеш обновления неверен. Текущая версия сохранена.' }
        $status = 'Не удалось сохранить обновление. Проверьте права записи в папку BAT.'
        $file = $env:LOX_SELF
        $next = $file + '.' + [Guid]::NewGuid().ToString('N') + '.tmp'
        try {
            [IO.File]::WriteAllBytes($next,$bytes)
            [IO.File]::Replace($next,$file,($file + '.previous'),$true)
        } finally { if ([IO.File]::Exists($next)) { [IO.File]::Delete($next) } }
        Write-Host "    Обновлено до $version. Перезапуск..." -ForegroundColor Green
        exit 42
    } catch { return $status }
}

function Show-Logo {
    if (-not [Console]::IsOutputRedirected) { Clear-Host }
    Write-Host @'
    ____________________________________________________________
   /                                                            \
  |     __       ____   _  __       _____               _____    |
  |    / /      / __ \ | |/ /      |     |    ___      |     |   |
  |   / /      / / / / |   /       | PC1 |-->|ZIP|---->| PC2 |   |
  |  / /___   / /_/ / /   |        |_____|   |___|     |_____|   |
  | /_____/   \____/ /_/|_|         _|_|_               _|_|_    |
  |  T E C H N O L O G I E S         PROJECT ZOMBOID  //  MP     |
   \____________________________________________________________/
'@ -ForegroundColor Cyan
    Write-Host "    LOX REMASTERED  $loxVersion    $updateStatus" -ForegroundColor Gray
    Write-Host '    Добро пожаловать, выживший!' -ForegroundColor Yellow
    Write-Host '    Сохраните мир и закройте игру и сервер перед переносом.'
    Write-Host
}

# Встроенный .NET обрабатывает файлы мира потоково, включая большие ZIP64.
function Initialize-Transfer {
    if ('LoxSave' -as [type]) { return }
    Add-Type -ReferencedAssemblies 'System.IO.Compression','System.IO.Compression.FileSystem','System.Core' -TypeDefinition @'
using System;
using System.IO;
using System.IO.Compression;
using System.Text;
using System.Text.RegularExpressions;
using System.Collections.Generic;
using System.Security.Cryptography;
using System.Runtime.InteropServices;

[assembly: DefaultDllImportSearchPaths(DllImportSearchPath.System32)]

// Системная SQLite Windows 10/11. Все запросы только для чтения.
public static class LoxPlayers {
    const string Lib = "winsqlite3.dll";
    [DllImport(Lib, CallingConvention=CallingConvention.Cdecl)]
    static extern int sqlite3_open_v2(byte[] file, out IntPtr db, int flags, IntPtr vfs);
    [DllImport(Lib, CallingConvention=CallingConvention.Cdecl)]
    static extern int sqlite3_prepare_v2(IntPtr db, string sql, int length, out IntPtr statement, IntPtr tail);
    [DllImport(Lib, CallingConvention=CallingConvention.Cdecl)]
    static extern int sqlite3_step(IntPtr statement);
    [DllImport(Lib, CallingConvention=CallingConvention.Cdecl)]
    static extern IntPtr sqlite3_column_text16(IntPtr statement, int column);
    [DllImport(Lib, CallingConvention=CallingConvention.Cdecl)]
    static extern int sqlite3_finalize(IntPtr statement);
    [DllImport(Lib, CallingConvention=CallingConvention.Cdecl)]
    static extern int sqlite3_close(IntPtr db);

    static IEnumerable<string[]> Query(IntPtr db, string sql, int columns) {
        IntPtr stmt;
        if (sqlite3_prepare_v2(db,sql,-1,out stmt,IntPtr.Zero) != 0)
            throw new InvalidDataException("Не удалось прочитать таблицы players.db. Проверьте версию и тип сохранения.");
        try {
            int rc;
            while ((rc = sqlite3_step(stmt)) == 100) {
                var row = new string[columns];
                for (int i=0; i<columns; i++)
                    row[i] = Marshal.PtrToStringUni(sqlite3_column_text16(stmt,i)) ?? "";
                yield return row;
            }
            if (rc != 101) throw new InvalidDataException("Ошибка чтения players.db.");
        } finally { sqlite3_finalize(stmt); }
    }

    public sealed class Player {
        public string Login, SteamId, Character, Slot;
        public bool Dead;
    }

    static IntPtr OpenReadOnly(string path) {
        if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0)
            throw new IOException("База данных является ссылкой.");
        var uri = Encoding.UTF8.GetBytes(new Uri(path).AbsoluteUri + "?immutable=1\0");
        const int ReadOnly = 1, UriFilename = 64;
        IntPtr db;
        if (sqlite3_open_v2(uri,out db,ReadOnly | UriFilename,IntPtr.Zero) == 0) return db;
        if (db != IntPtr.Zero) sqlite3_close(db);
        throw new IOException("Не удалось прочитать " + Path.GetFileName(path) + ". Закройте игру и сервер.");
    }

    // В некоторых сохранениях SteamID есть только в whitelist. В файлы ничего не записываем.
    static void CheckAccounts(List<Player> players, string path, string profile) {
        if (!File.Exists(path) || !players.Exists(p => p.SteamId == "" || p.SteamId == "0")) return;
        IntPtr db = OpenReadOnly(path);
        try {
            var ids = new Dictionary<string,string>(StringComparer.Ordinal);
            foreach (var row in Query(db,"SELECT world,username,CAST(steamid AS TEXT) FROM whitelist",3)) {
                if (row[0] != profile || row[2] == "" || row[2] == "0") continue;
                string prev;
                if (ids.TryGetValue(row[1],out prev) && prev != row[2]) ids[row[1]] = "";
                else ids[row[1]] = row[2];
            }
            foreach (var p in players) {
                string id;
                if ((p.SteamId == "" || p.SteamId == "0") && ids.TryGetValue(p.Login,out id))
                    p.SteamId = id;
            }
        } catch (InvalidDataException) {
            // У части версий нет такой таблицы. Без привязки проверка при установке не пройдёт.
        } finally { sqlite3_close(db); }
    }

    public static Player[] Read(string root, string profile) {
        string path = Path.Combine(root,"Saves","Multiplayer",profile,"players.db");
        if (!File.Exists(path) || new FileInfo(path).Length == 0)
            throw new InvalidDataException("Нет данных players.db. Перенос без персонажей остановлен.");
        IntPtr db = OpenReadOnly(path);
        try {
            foreach (var check in Query(db,"PRAGMA quick_check(1)",1))
                if (check[0] != "ok") throw new InvalidDataException("SQLite обнаружила ошибку в players.db.");
            var players = new List<Player>();
            var slots = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            const string sql = "SELECT world,username,CAST(steamid AS TEXT),name,playerIndex,isDead,length(data) FROM networkPlayers";
            foreach (var row in Query(db,sql,7)) {
                if (row[0] != profile) continue;
                if (String.IsNullOrWhiteSpace(row[1]) || row[4] == "" || row[6] == "" || row[6] == "0")
                    throw new InvalidDataException("Неполная запись персонажа в players.db.");
                if (!slots.Add(row[1] + "\0" + row[4]))
                    throw new InvalidDataException("Один ник и слот принадлежат нескольким персонажам. Проверьте players.db.");
                players.Add(new Player {Login=row[1], SteamId=row[2], Character=row[3], Slot=row[4], Dead=row[5]=="1"});
            }
            if (players.Count == 0)
                throw new InvalidDataException("В players.db нет сетевых персонажей этого мира. Проверьте исходное имя сервера.");
            CheckAccounts(players,Path.Combine(root,"db",profile+".db"),profile);
            return players.ToArray();
        } finally { if (db != IntPtr.Zero) sqlite3_close(db); }
    }
}

public sealed class LoxSave : IDisposable {
    const string Meta = "LOX-PZ-MP.txt";
    const string Format = "LOX technologies / PZ MP / 1";
    static readonly StringComparer Names = StringComparer.OrdinalIgnoreCase;
    static readonly Regex Device = new Regex(@"^(CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|(?:COM|LPT)[0-9¹²³]) *(\.|$)",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    static readonly char[] Invalid = Path.GetInvalidFileNameChars();
    readonly ZipArchive zip;
    readonly string expected;
    readonly string[] parts;
    public readonly string Name, Build;
    public long Bytes { get; private set; }
    public int Count { get; private set; }
    public int MapChunks { get; private set; }
    // B41: map_X_Y.bin. B42: map/X/Y.bin, встречается и map/map_X_Y.bin.
    // Счётчик не фильтрует архив: в него входит вся папка мира, включая данные модов.
    static readonly Regex Chunk = new Regex(
        @"^(?:map_-?\d+_-?\d+|map/(?:-?\d+/-?\d+|(?:map_)?-?\d+_-?\d+))\.bin$",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    public bool HasPlayers { get; private set; }
    public bool HasDb { get; private set; }

    // Поиск в ширину без чтения содержимого миров, чужих профилей и резервных копий.
    public static IEnumerable<string> Scan(string[] starts) {
        var skip = new HashSet<string>(new[] {
            "Windows","Program Files","Program Files (x86)","ProgramData","Users","AppData",
            "node_modules","SteamApps","LOX_Backups","Backups","Backup","Temp"
        }, Names);
        var queue = new Queue<DirectoryInfo>();
        var seen = new HashSet<string>(Names);
        foreach (string start in starts) queue.Enqueue(new DirectoryInfo(start));
        var clock = System.Diagnostics.Stopwatch.StartNew();
        for (int level=0; level<=5 && queue.Count>0; level++) {
            int remaining = queue.Count;
            while (remaining-- > 0) {
                if (seen.Count >= 20000 || clock.Elapsed.TotalSeconds > 8) {
                    Console.WriteLine("    Поиск ограничен по времени или числу папок. Можно указать путь вручную.");
                    yield break;
                }
                DirectoryInfo dir = queue.Dequeue();
                if (!seen.Add(dir.FullName)) continue;
                DirectoryInfo[] children;
                try {
                    if ((dir.Attributes & (FileAttributes.ReparsePoint | FileAttributes.Offline)) != 0) continue;
                    children = dir.GetDirectories();
                } catch (IOException) { continue; }
                  catch (UnauthorizedAccessException) { continue; }
                foreach (DirectoryInfo child in children) {
                    if ((child.Attributes & (FileAttributes.ReparsePoint | FileAttributes.Offline |
                         FileAttributes.Hidden | FileAttributes.System)) != 0) continue;
                    if (Names.Equals(child.Name,"Saves")) {
                        if (Directory.Exists(Path.Combine(child.FullName,"Multiplayer"))) yield return dir.FullName;
                    } else if (level < 5 && !skip.Contains(child.Name) && !child.Name.StartsWith(".") &&
                               queue.Count < 20000) queue.Enqueue(child);
                }
            }
        }
    }

    static void CheckName(string s) {
        if (String.IsNullOrWhiteSpace(s) || s.Length > 255 || s.IndexOfAny(Invalid) >= 0 ||
            s.EndsWith(".") || s.EndsWith(" ") || Device.IsMatch(s))
            throw new InvalidDataException("Недопустимое имя файла в сохранении.");
    }

    // Каждому профилю принадлежит одна папка мира и точный набор соседних файлов.
    static string[] Profile(string name) {
        CheckName(name);
        if (name.EndsWith("_player", StringComparison.OrdinalIgnoreCase) ||
            Names.Equals(name,"ServerList") || Names.Equals(name,"ServerListSteam"))
            throw new InvalidDataException("Клиентские данные нельзя переносить как сервер.");
        string ini = "Server/" + name, db = "db/" + name + ".db";
        return new[] { "Saves/Multiplayer/" + name, ini + ".ini", ini + "_SandboxVars.lua",
            ini + "_spawnregions.lua", ini + "_spawnpoints.lua", db, db + "-wal", db + "-shm", db + "-journal" };
    }

    static string Under(string root, string relative) {
        string prefix = Path.GetFullPath(root).TrimEnd('\\') + "\\";
        string path = Path.GetFullPath(Path.Combine(prefix, relative));
        if (!path.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Путь выходит за пределы выбранной папки.");
        return path;
    }

    static void NoLink(string path) {
        if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0)
            throw new IOException("Ссылка или точка подключения в пути: " + path);
    }

    static List<string> Existing(string root, string[] items) {
        var found = new List<string>();
        foreach (string part in items) {
            string path = root;
            foreach (string segment in part.Split('/')) {
                path = Under(path, segment);
                if (Directory.Exists(path) || File.Exists(path)) NoLink(path);
            }
            if (Directory.Exists(path) || File.Exists(path)) {
                if (Directory.Exists(path) != (part == items[0]))
                    throw new IOException("Проверьте тип файла или папки: " + path);
                found.Add(part);
            }
        }
        return found;
    }

    // Хеш включает имя профиля, версию, пути, размеры и содержимое в порядке ZIP.
    sealed class Transfer : IDisposable {
        readonly SHA256 sha = SHA256.Create();
        readonly byte[] buffer = new byte[131072];
        DateTime next = DateTime.UtcNow.AddSeconds(2);
        int count;
        public Transfer(string name, string build) { AddText(name); AddText(build); }
        void AddText(string text) {
            byte[] data = Encoding.UTF8.GetBytes(text + "\0");
            sha.TransformBlock(data, 0, data.Length, data, 0);
        }
        public void Copy(string path, long size, Stream input, Stream output) {
            AddText(path);
            AddText(size.ToString(System.Globalization.CultureInfo.InvariantCulture));
            int n;
            while ((n = input.Read(buffer, 0, buffer.Length)) > 0) {
                size -= n;
                if (size < 0) throw new InvalidDataException("Неверный размер: " + path);
                sha.TransformBlock(buffer, 0, n, buffer, 0);
                output.Write(buffer, 0, n);
            }
            if (size != 0) throw new InvalidDataException("Файл прочитан не полностью: " + path);
            count++;
            if (DateTime.UtcNow >= next) {
                Console.Write("\r    Обработано файлов: {0}    ", count);
                next = DateTime.UtcNow.AddSeconds(2);
            }
        }
        public string Finish() {
            sha.TransformFinalBlock(new byte[0],0,0);
            return BitConverter.ToString(sha.Hash).Replace("-","");
        }
        public void Dispose() { sha.Dispose(); }
    }

    // Обходим все файлы, включая скрытые, и пустые папки.
    static void Walk(string root, string relative, Action<string,string> visit) {
        string path = Under(root, relative);
        NoLink(path);
        if (Directory.Exists(path)) {
            bool empty = true;
            foreach (string child in Directory.EnumerateFileSystemEntries(path)) {
                empty = false;
                Walk(root,relative + "/" + Path.GetFileName(child),visit);
            }
            if (empty) visit(relative + "/",null);
        } else visit(relative,path);
    }

    // Собираем недостающие Workshop ID только в копии INI. Список Mods, Map и
    // остальные параметры сервера сохраняют исходный порядок и содержимое.
    static Stream ReadSource(string path, string addWorkshop) {
        if (String.IsNullOrEmpty(addWorkshop))
            return File.Open(path,FileMode.Open,FileAccess.Read,FileShare.Read);
        if (!Regex.IsMatch(addWorkshop,@"\A[1-9][0-9]{0,19}(;[1-9][0-9]{0,19})*\z"))
            throw new InvalidDataException("Неверный список Steam Workshop.");
        var utf8 = new UTF8Encoding(false,true);
        string text = utf8.GetString(File.ReadAllBytes(path));
        var line = new Regex(@"(?im)^[ \t\uFEFF]*WorkshopItems[ \t]*=[^\r\n]*");
        var matches = line.Matches(text);
        if (matches.Count > 1) throw new InvalidDataException("В INI несколько строк WorkshopItems.");
        if (matches.Count == 0) text += "\r\nWorkshopItems=" + addWorkshop + "\r\n";
        else {
            string original = matches[0].Value.TrimEnd(' ','\t',';');
            text = line.Replace(text,original + (original.EndsWith("=") ? "" : ";") + addWorkshop,1);
        }
        return new MemoryStream(utf8.GetBytes(text),false);
    }

    static void Pack(ZipArchive output, Transfer copy, string relative, string path, string addWorkshop) {
        if (path == null) {
            output.CreateEntry(relative);
            copy.Copy(relative,0,Stream.Null,Stream.Null);
            return;
        }
        using (var file = ReadSource(path,addWorkshop)) {
            var entry = output.CreateEntry(relative, CompressionLevel.Fastest);
            DateTime stamp = File.GetLastWriteTime(path);
            if (stamp.Year >= 1980 && stamp.Year <= 2107) entry.LastWriteTime = stamp;
            using (var dest = entry.Open()) copy.Copy(relative, file.Length, file, dest);
        }
    }

    public static int Export(string root, string name, string build, string target, string addWorkshop) {
        string[] items = Profile(name);
        var found = Existing(root, items);
        if (!found.Contains(items[0]) || !found.Contains(items[1]))
            throw new IOException("Нужны папка серверного мира и его файл Server\\" + name + ".ini");
        if (Path.GetFullPath(target).StartsWith(Under(root,items[0]) + "\\", StringComparison.OrdinalIgnoreCase))
            throw new IOException("Перенесите BAT из папки мира в другую папку.");
        string temp = target + "." + Guid.NewGuid().ToString("N") + ".part";
        bool created = false;
        try {
            using (var file = new FileStream(temp,FileMode.CreateNew,FileAccess.Write)) {
                created = true;
                using (var output = new ZipArchive(file,ZipArchiveMode.Create,false,Encoding.UTF8))
                using (var copy = new Transfer(name,build)) {
                    foreach (string part in found)
                        Walk(root,part,(key,path) => Pack(output,copy,key,path,key == items[1] ? addWorkshop : null));
                    using (var writer = new StreamWriter(output.CreateEntry(Meta).Open(),new UTF8Encoding(false)))
                        writer.Write(String.Join("\n",Format,name,build,copy.Finish()));
                }
            }
            Console.WriteLine("\n    Проверяю архив по SHA-256...");
            int chunks;
            using (var check = new LoxSave(temp)) {
                check.Unpack(null);
                Console.WriteLine("\n    Сверяю ZIP с исходной картой и всеми файлами мира...");
                check.VerifyOnDisk(root,addWorkshop);
                chunks = check.MapChunks;
            }
            File.Move(temp,target);
            return chunks;
        } finally { if (created && File.Exists(temp)) File.Delete(temp); }
    }

    public LoxSave(string path) {
        zip = ZipFile.OpenRead(path);
        try {
            var meta = zip.GetEntry(Meta);
            if (meta == null || meta.Length > 2048)
                throw new InvalidDataException("Нужен ZIP, созданный в пункте 1 этого скрипта.");
            var buffer = new byte[2049];
            int used = 0, n;
            using (var src = meta.Open())
                while ((n = src.Read(buffer,used,buffer.Length-used)) > 0) used += n;
            string[] info = Encoding.UTF8.GetString(buffer,0,used).Split('\n');
            if (used != meta.Length || info.Length != 4 || info[0] != Format ||
                !Regex.IsMatch(info[2],@"^(?:[0-9]+(?:\.[0-9]+){1,4}|\?)$") || info[2].Length > 32 ||
                !Regex.IsMatch(info[3],@"^[A-F0-9]{64}$"))
                throw new InvalidDataException("Повреждено описание архива LOX.");
            Name = info[1]; Build = info[2]; expected = info[3];
            parts = Profile(Name);
            var allowed = new HashSet<string>(parts,Names);
            allowed.Remove(parts[0]);
            var seen = new HashSet<string>(Names);
            foreach (var e in zip.Entries) {
                string key = e.FullName;
                if (e == meta) continue;
                bool dir = key.EndsWith("/",StringComparison.Ordinal);
                string plain = dir ? key.Substring(0,key.Length-1) : key;
                foreach (string segment in plain.Split('/')) CheckName(segment);
                if (!seen.Add(plain)) throw new InvalidDataException("Повторяющийся путь в ZIP.");
                if (plain.StartsWith(parts[0] + "/",StringComparison.OrdinalIgnoreCase)) {
                    if (!dir && Chunk.IsMatch(plain.Substring(parts[0].Length + 1))) {
                        if (e.Length == 0) throw new InvalidDataException("Пустой файл участка карты: " + key);
                        MapChunks++;
                    }
                } else if (dir || !allowed.Contains(plain)) {
                    throw new InvalidDataException("Посторонний файл в ZIP: " + key);
                }
                if (dir && e.Length != 0) throw new InvalidDataException("Повреждённая папка в ZIP.");
                Bytes = checked(Bytes + e.Length);
                if (!dir) Count++;
            }
            if (MapChunks == 0)
                throw new InvalidDataException("Нет файлов участков карты. Для переноса построек и ящиков нужен сохранённый мир хоста.");
            if (!seen.Contains(parts[1])) throw new InvalidDataException("Нет настроек сервера.");
            HasPlayers = seen.Contains(parts[0] + "/players.db");
            HasDb = seen.Contains(parts[5]);
        } catch { zip.Dispose(); throw; }
    }

    void Unpack(string stage) {
        using (var copy = new Transfer(Name,Build)) {
            foreach (var e in zip.Entries) {
                if (e.FullName == Meta) continue;
                string path = stage == null ? null : Under(stage,e.FullName);
                bool dir = e.FullName.EndsWith("/",StringComparison.Ordinal);
                if (stage != null) Directory.CreateDirectory(dir ? path : Path.GetDirectoryName(path));
                using (var src = e.Open())
                using (var dest = stage == null || dir ? Stream.Null : File.Open(path,FileMode.CreateNew,FileAccess.Write))
                    copy.Copy(e.FullName,e.Length,src,dest);
                if (stage != null && !dir) File.SetLastWriteTime(path,e.LastWriteTime.LocalDateTime);
            }
            if (copy.Finish() != expected)
                throw new InvalidDataException("Проверка SHA-256 не пройдена. Запросите ZIP повторно.");
        }
    }

    // Независимо сверяем фактический состав каталога и повторно читаем данные с диска.
    // Считаем SHA-256 в порядке ZIP, чтобы порядок файлов в NTFS не влиял на результат.
    void VerifyOnDisk(string root, string addWorkshop = null) {
        int entries = 0;
        foreach (string part in Existing(root,parts)) {
            Walk(root,part,(key,path) => {
                if (zip.GetEntry(key) == null)
                    throw new IOException("Состав мира изменился. В ZIP нет файла или папки: " + key);
                entries++;
            });
        }
        if (entries != zip.Entries.Count - 1)
            throw new IOException("Набор файлов мира на диске не совпадает с ZIP.");
        using (var copy = new Transfer(Name,Build)) {
            foreach (var e in zip.Entries) {
                if (e.FullName == Meta) continue;
                if (e.FullName.EndsWith("/",StringComparison.Ordinal)) {
                    copy.Copy(e.FullName,0,Stream.Null,Stream.Null);
                    continue;
                }
                using (var file = ReadSource(Under(root,e.FullName),e.FullName == parts[1] ? addWorkshop : null))
                    copy.Copy(e.FullName,e.Length,file,Stream.Null);
            }
            if (copy.Finish() != expected)
                throw new IOException("Данные мира на диске отличаются от ZIP. Закройте игру и сервер и повторите перенос.");
        }
    }
    public string Settings() {
        var ini = zip.GetEntry(parts[1]);
        if (ini == null || ini.Length > 2097152) throw new InvalidDataException("Проверьте INI сервера в архиве.");
        using (var stream = ini.Open()) {
            var data = new byte[(int)ini.Length];
            int pos = 0, n;
            while (pos < data.Length && (n=stream.Read(data,pos,data.Length-pos)) > 0) pos += n;
            if (pos != data.Length || stream.ReadByte() != -1) throw new InvalidDataException("Повреждён INI.");
            return Encoding.UTF8.GetString(data).TrimStart('\uFEFF');
        }
    }

    // Диагностика только читает архив и текущую папку. Изменения после игры допустимы.
    public sealed class Report {
        public int Same, Changed, Missing, Extra;
        public string FirstMissing, FirstChanged, Area, AreaPath;
        public DateTime Latest;
    }

    static bool MatchesFile(ZipArchiveEntry entry, string file, byte[] a, byte[] b) {
        NoLink(file);
        using (var disk = File.Open(file,FileMode.Open,FileAccess.Read,FileShare.ReadWrite)) {
            if (disk.Length != entry.Length) return false;
            using (var input = entry.Open()) {
                int n;
                while ((n = input.Read(a,0,a.Length)) > 0) {
                    if (disk.Read(b,0,n) != n) return false;
                    for (int i=0; i<n; i++) if (a[i]!=b[i]) return false;
                }
                return disk.ReadByte() == -1;
            }
        }
    }

    public Report CompareMap(string root, string coordinates) {
        Unpack(null);
        var result = new Report();
        string prefix = parts[0] + "/";
        string[] xy = String.IsNullOrEmpty(coordinates) ? null : coordinates.Split(',');
        var files = new HashSet<string>(Names);
        foreach (var part in Existing(root,parts)) {
            if (part != parts[0]) continue;
            Walk(root,part,(key,path) => {
                if (path != null && Chunk.IsMatch(key.Substring(prefix.Length))) files.Add(key);
            });
        }
        var a = new byte[65536];
        var b = new byte[65536];
        foreach (var e in zip.Entries) {
            if (!e.FullName.StartsWith(prefix,StringComparison.OrdinalIgnoreCase)) continue;
            string key = e.FullName.Substring(prefix.Length);
            if (!Chunk.IsMatch(key)) continue;
            if (e.LastWriteTime.LocalDateTime > result.Latest) result.Latest = e.LastWriteTime.LocalDateTime;
            string status;
            if (!files.Remove(e.FullName)) {
                result.Missing++;
                if (result.FirstMissing == null) result.FirstMissing = key;
                status = "файл есть в ZIP, на диске отсутствует";
            } else if (MatchesFile(e,Under(root,e.FullName),a,b)) {
                result.Same++;
                status = "совпадает с архивом побайтно";
            } else {
                result.Changed++;
                if (result.FirstChanged == null) result.FirstChanged = key;
                status = "отличается от архива";
            }
            if (xy != null && xy.Length == 2) {
                int size = key.StartsWith("map/",StringComparison.OrdinalIgnoreCase) ? 8 : 10;
                var nums = Regex.Matches(key,@"-?\d+");
                if (Math.Floor(Int32.Parse(xy[0])/(double)size) == Int32.Parse(nums[0].Value) &&
                    Math.Floor(Int32.Parse(xy[1])/(double)size) == Int32.Parse(nums[1].Value)) {
                    result.AreaPath = key;
                    result.Area = status;
                }
            }
        }
        result.Extra = files.Count;
        return result;
    }

    public void Dispose() { zip.Dispose(); }
    public string[] Conflicts(string root) { return Existing(root,parts).ToArray(); }

    static void MovePart(string from, string to, string part) {
        string src = Under(from,part), dest = Under(to,part);
        NoLink(src);
        Directory.CreateDirectory(Path.GetDirectoryName(dest));
        if (Directory.Exists(src)) Directory.Move(src,dest);
        else File.Move(src,dest);
    }

    // Установка и резервная копия на том же диске. Мир заменяем целиком.
    public string Install(string root, string[] confirmed, Action<LoxPlayers.Player[]> checkPlayers) {
        string id = Guid.NewGuid().ToString("N");
        string stage = Under(root,".lox-" + id);
        string backups = Under(root,"LOX_Backups");
        string backup = Under(backups,DateTime.Now.ToString("yyyy-MM-dd_HH-mm-ss") + "_" + id.Substring(0,6));
        if (!root.StartsWith(@"\\",StringComparison.Ordinal)) {
            var drive = new DriveInfo(Path.GetPathRoot(root));
            if (drive.IsReady && drive.AvailableFreeSpace < Bytes)
                throw new IOException("Недостаточно места для распаковки мира.");
        }
        if (Directory.Exists(stage) || Directory.Exists(backup)) throw new IOException("Папка уже существует.");
        Directory.CreateDirectory(stage);
        try {
            Unpack(stage);
            // Сначала проверяем учётную запись в распакованной копии. Старый мир ещё на месте.
            checkPlayers(LoxPlayers.Read(stage,Name));
            var old = Existing(root,parts);
            if (confirmed == null || !System.Linq.Enumerable.SequenceEqual(old,confirmed,Names))
                throw new IOException("Список файлов изменился. Повторите установку.");
            var fresh = Existing(stage,parts);
            if (old.Count > 0) {
                if (Directory.Exists(backups)) NoLink(backups);
                Directory.CreateDirectory(backup);
                Console.WriteLine("\n    Сохраняю предыдущую версию...");
            }
            var saved = new Stack<string>();
            var placed = new Stack<string>();
            try {
                foreach (string part in old) {
                    MovePart(root,backup,part);
                    saved.Push(part);
                }
                foreach (string part in fresh) {
                    MovePart(stage,root,part);
                    placed.Push(part);
                }
                Console.WriteLine("\n    Сверяю установленную карту и все файлы мира с ZIP...");
                VerifyOnDisk(root);
            } catch (Exception failure) {
                bool trouble = false;
                foreach (string part in placed) {
                    try { MovePart(root,stage,part); } catch { trouble = true; }
                }
                foreach (string part in saved) {
                    try { MovePart(backup,root,part); } catch { trouble = true; }
                }
                if (trouble) throw new IOException("Откат неполный. Проверьте папку Zomboid и копию: " + backup);
                if (old.Count > 0) {
                    // Удаляем только пустые каталоги после успешного отката.
                    foreach (string dir in new[] {"Saves/Multiplayer","Saves","Server","db",""}) {
                        string path = dir == "" ? backup : Under(backup,dir);
                        try { if (Directory.Exists(path)) Directory.Delete(path,false); } catch (IOException) {}
                    }
                }
                string reason = (failure.HResult & 65535) == 32
                    ? "Файл занят. Закройте игру, сервер и программы, открывшие файлы мира."
                    : failure.Message;
                throw new IOException("Установка отменена. Исходные данные сохранены. " + reason);
            }
            return old.Count > 0 ? backup : null;
        } finally {
            try {
                if (Directory.Exists(stage) && Names.Equals(stage,Under(root,".lox-" + id))) {
                    NoLink(stage);
                    Directory.Delete(stage,true);
                }
            } catch { Console.WriteLine("\n    Осталась временная папка: " + stage); }
        }
    }
}
'@
}

function Read-Answer([string]$prompt) {
    Write-Host "    $prompt > " -ForegroundColor Cyan -NoNewline
    $value = [Console]::ReadLine()
    if ($null -eq $value) { exit 0 }
    if ([Console]::IsInputRedirected) { Write-Host }
    return $value.Trim().Trim('"')
}

function Get-GameBuild {
    $versionPath = [IO.Path]::Combine($root, 'version.txt')
    if ([IO.File]::Exists($versionPath)) {
        $line = Get-Content -LiteralPath $versionPath -TotalCount 1
        if ($line -match '^([0-9]+(?:\.[0-9]+){1,4})' -and $Matches[1].Length -le 32) { return $Matches[1] }
    }
    return '?'
}

function Assert-GameClosed {
    $running = Get-Process -Name ProjectZomboid*,ZomboidServer* -ErrorAction SilentlyContinue
    if ($running) { throw 'Закройте Project Zomboid и дождитесь остановки сервера.' }
}

function Format-Size([long]$bytes) {
    if ($bytes -ge 1GB) { return ('{0:N2} ГБ' -f ($bytes / 1GB)) }
    if ($bytes -ge 1MB) { return ('{0:N1} МБ' -f ($bytes / 1MB)) }
    if ($bytes -ge 1KB) { return ('{0:N1} КБ' -f ($bytes / 1KB)) }
    return "$bytes Б"
}

function Select-Location([bool]$folder) {
    Add-Type -AssemblyName System.Windows.Forms
    if ($folder) {
        $dialog = [Windows.Forms.FolderBrowserDialog]::new()
        $dialog.Description = 'Выберите папку Zomboid, в которой находятся Saves и Server'
        if ([IO.Directory]::Exists($root)) { $dialog.SelectedPath = $root }
    } else {
        $dialog = [Windows.Forms.OpenFileDialog]::new()
        $dialog.Title = 'LOX technologies | Выберите архив мира'
        $dialog.InitialDirectory = $toolDir
        $dialog.Filter = 'Архивы ZIP (*.zip)|*.zip'
    }
    try {
        if ($dialog.ShowDialog() -eq 'OK') {
            if ($folder) { return $dialog.SelectedPath }
            return $dialog.FileName
        }
    } finally { $dialog.Dispose() }
}

function Get-SteamCachePath {
    # Читаем параметр запуска только из секции Project Zomboid в профиле Steam.
    try {
        $steam = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Valve\Steam' -Name SteamPath
        $user = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Valve\Steam\ActiveProcess' -Name ActiveUser -ErrorAction SilentlyContinue
        $data = [IO.Path]::Combine($steam,'userdata')
        if (!$user) {
            $users = @(Get-ChildItem -LiteralPath $data -Directory | Where-Object Name -Match '^[1-9]\d*$')
            if ($users.Count -ne 1) { return }
            $user = $users[0].Name
        }
        $vdf = [IO.Path]::Combine($data,[string]$user,'config\localconfig.vdf')
        if (![IO.File]::Exists($vdf)) { return }
        $inGame = $false
        $depth = 0
        foreach ($line in [IO.File]::ReadLines($vdf)) {
            if (!$inGame) {
                if ($line.Trim() -eq '"108600"') { $inGame = $true }
                continue
            }
            if ($line.Trim() -eq '{') { $depth++ }
            if ($line.Trim() -eq '}') {
                $depth--
                if (!$depth) { $inGame = $false }
            }
            if ($depth -ne 1 -or $line -notmatch '^\s*"LaunchOptions"\s+"(.*)"\s*$') { continue }
            $opts = $Matches[1].Replace('\"','"').Replace('\\','\')
            if ($opts -match '(?:^|\s|")-cachedir\s*=\s*(?:"([^"]+)"|([^"\s]+))') {
                $value = [Environment]::ExpandEnvironmentVariables(($Matches[1] + $Matches[2]).Trim())
                if ($value -match '^[A-Za-z]:[\\/].+' -and $value -notmatch '[*?<>|]') {
                    $dir = [IO.DirectoryInfo]::new($value)
                    if ($dir.Parent) { return $dir.FullName }
                }
            }
        }
    } catch { return }
}

function Get-CurrentSteamPlayer([string]$knownNick = '') {
    $key = 'HKCU:\Software\Valve\Steam'
    $active = Get-ItemPropertyValue -LiteralPath "$key\ActiveProcess" -Name ActiveUser -ErrorAction SilentlyContinue
    if (!$active) { throw 'Запустите Steam под своим аккаунтом и повторите установку. Игра должна быть закрыта.' }
    $id = [long]$active -band 4294967295L
    $steam = Get-ItemPropertyValue -LiteralPath $key -Name SteamPath
    $vdf = [IO.Path]::Combine($steam,'userdata',[string]$id,'config\localconfig.vdf')
    $nick = ''
    if ([IO.File]::Exists($vdf)) {
        $inFriends = $false
        $depth = 0
        foreach ($line in [IO.File]::ReadLines($vdf)) {
            if (!$inFriends) {
                if ($line.Trim() -eq '"friends"') { $inFriends = $true }
                continue
            }
            if ($line.Trim() -eq '{') { $depth++ }
            if ($line.Trim() -eq '}') { $depth--; if (!$depth) { break } }
            if ($depth -eq 1 -and $line -match '^\s*"PersonaName"\s+"(.*)"\s*$') {
                $nick = $Matches[1].Replace('\"','"').Replace('\\','\')
                break
            }
        }
    }
    if (!$nick) { $nick = $knownNick }
    if (!$nick) { $nick = Read-Answer 'Не удалось прочитать ник. Введите текущий ник профиля Steam' }
    if (!$nick) { throw 'Без ника Steam невозможно проверить персонажа.' }
    [pscustomobject]@{ Id = [string](76561197960265728L + $id); Nick = $nick }
}

function Assert-PlayerIdentity($players,$account) {
    $current = Get-CurrentSteamPlayer $account.Nick
    if ($account.Id -ne $current.Id -or $account.Nick -cne $current.Nick) {
        throw 'Во время установки сменился профиль Steam. Повторите проверку.'
    }
    $mine = @($players | Where-Object { $_.Login -ceq $account.Nick -or $_.Login -ceq $account.Id })
    if (!$mine.Count) {
        if ($players.SteamId -contains $account.Id) {
            throw 'SteamID найден под другим ником. Верните прежний ник Steam и повторите установку.'
        }
        throw 'В этом мире не найден ваш сетевой персонаж. Проверьте аккаунт, ник Steam и выбранный ZIP.'
    }
    foreach ($p in $mine) {
        if ($p.SteamId -and $p.SteamId -ne '0' -and $p.SteamId -ne $account.Id) {
            throw 'Такой ник принадлежит другому SteamID. Установка остановлена, чтобы не перепутать персонажей.'
        }
    }
    if (@($mine | Where-Object { !$_.SteamId -or $_.SteamId -eq '0' }).Count) {
        throw 'В базах мира и сервера нет однозначной привязки вашего ника к SteamID. Установка остановлена.'
    }
    if (@($players | Where-Object { $_.SteamId -eq $account.Id -and $_.Login -cne $account.Nick -and $_.Login -cne $account.Id }).Count) {
        throw 'У этого SteamID несколько ников в сохранении. Проверьте привязки персонажей у прежнего хоста.'
    }
    foreach ($p in $mine) {
        $character = $p.Character -replace '[\x00-\x1f\x7f]', ''
        Write-Host "    SteamID и ник совпали. Персонаж — $character, слот $($p.Slot)." -ForegroundColor Green
        if ($p.Dead) { Write-Host '    В сохранении этот персонаж отмечен погибшим.' -ForegroundColor Yellow }
    }
}

function Get-SaveInfo([string]$path, [string]$source) {
    $mp = [IO.Path]::Combine($path,'Saves','Multiplayer')
    $server = [IO.Path]::Combine($path,'Server')
    $hasMP = [IO.Directory]::Exists($mp)
    $hasServer = [IO.Directory]::Exists($server)
    $hasDb = [IO.Directory]::Exists([IO.Path]::Combine($path,'db'))
    $children = @(if ($hasMP) { Get-ChildItem -LiteralPath $mp -Directory -ErrorAction SilentlyContinue })
    $clients = @($children | Where-Object Name -Like '*_player')
    $worlds = @($children | Where-Object {
        $_.Name -notlike '*_player' -and [IO.File]::Exists([IO.Path]::Combine($server,($_.Name + '.ini')))
    } | Sort-Object LastWriteTime -Descending)
    [pscustomobject]@{
        Path = $path; Source = $source; Worlds = $worlds; Clients = $clients.Count
        HasMP = $hasMP; HasServer = $hasServer; HasDb = $hasDb
        Unmatched = $children.Count - $clients.Count - $worlds.Count
    }
}

function Find-SaveRoots([switch]$Scan) {
    $steamPath = Get-SteamCachePath
    $drives = @([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady } |
        ForEach-Object { $_.RootDirectory.FullName })
    $paths = @(
        $steamPath
        $defaultRoot
        foreach ($base in @($env:USERPROFILE, $env:OneDrive, $env:LOCALAPPDATA, $env:APPDATA,
                [Environment]::GetFolderPath('MyDocuments'), [Environment]::GetFolderPath('DesktopDirectory'),
                "$env:USERPROFILE\Documents", "$env:USERPROFILE\Saved Games", "$env:USERPROFILE\Desktop",
                $toolDir) + $drives) {
            if (!$base) { continue }
            [IO.Path]::Combine($base,'Zomboid')
            [IO.Path]::Combine($base,'Project Zomboid')
        }
        if ($env:OneDrive) { [IO.Path]::Combine($env:OneDrive,'Documents','Zomboid') }
        foreach ($drive in $drives) { [IO.Path]::Combine($drive,'Games','Zomboid') }
        $dir = [IO.DirectoryInfo]::new($toolDir)
        for ($i=0; $dir -and $i -lt 4; $i++) { $dir.FullName; $dir = $dir.Parent }
        if ($Scan) {
            Write-Host '    Ищу Saves\Multiplayer на локальных дисках...' -ForegroundColor Cyan
            Initialize-Transfer
            [LoxSave]::Scan([string[]](@($env:USERPROFILE,$toolDir) + $drives))
        }
    )
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($candidate in $paths) {
        if (!$candidate) { continue }
        $path = [IO.Path]::GetFullPath($candidate).TrimEnd('\')
        if ($path.Length -le 2 -or !$seen.Add($path) -or $path -match '\\(?:LOX_Backups|\.lox-[0-9a-f]{32})(\\|$)') { continue }
        if ($path -eq $steamPath) { Get-SaveInfo $path 'Steam -cachedir'; continue }
        if (![IO.Directory]::Exists($path)) { continue }
        $info = Get-SaveInfo $path 'Автопоиск'
        if ($info.HasMP -or ($info.HasServer -and $info.HasDb) -or
            ([IO.File]::Exists("$path\options.ini") -and [IO.File]::Exists("$path\version.txt"))) { $info }
    }
}

function Show-SaveInfo($info) {
    Write-Host "    $($info.Source)    $($info.Path)" -ForegroundColor Gray
    $mp = if ($info.HasMP) { '+' } else { '-' }
    $server = if ($info.HasServer) { '+' } else { '-' }
    $db = if ($info.HasDb) { '+' } else { '-' }
    Write-Host "    [$mp] Saves\Multiplayer    [$server] Server    [$db] db"
    Write-Host "    Миров хоста — $($info.Worlds.Count)     Папок игроков — $($info.Clients)"
}

function Select-SaveRoot($choices) {
    if ($choices.Count -eq 1) { return $choices[0].Path }
    for ($i=0; $i -lt $choices.Count; $i++) {
        Write-Host ('    [{0}]  {1}  /  миров хоста — {2}' -f ($i+1),$choices[$i].Path,$choices[$i].Worlds.Count)
    }
    $index = Read-Answer 'Номер папки, 0 — назад'
    if ($index -eq '0' -or !$index) { return }
    if ($index -notmatch '^[1-9][0-9]*$' -or [int]$index -gt $choices.Count) { throw 'Нет такого номера.' }
    return $choices[[int]$index-1].Path
}

function Select-GameRoot {
    Write-Host '    Вставьте путь к данным игры или перетащите папку в это окно.'
    Write-Host '    [1] Автоопределение    [2] Поиск на дисках    [0] Назад'
    $path = Read-Answer 'Путь или номер, Enter — обзор'
    if ($path -eq '0') { return $manualRoot }
    if ($path -eq '1') { return }
    if ($path -eq '2') {
        $found = @(Find-SaveRoots -Scan)
        if (!$found.Count) { throw 'Данные игры не найдены. Укажите путь к папке с сохранениями.' }
        $selected = Select-SaveRoot $found
        if ($selected) { return $selected }
        return $manualRoot
    }
    if (!$path) { $path = Select-Location $true }
    if (!$path) { return $manualRoot }
    if (![IO.Directory]::Exists($path)) { throw 'Указанная папка не найдена.' }
    $dir = [IO.DirectoryInfo]::new($path)
    if ($dir.Parent.Name -eq 'Multiplayer' -and $dir.Parent.Parent.Name -eq 'Saves') { $dir = $dir.Parent }
    if ($dir.Name -eq 'Multiplayer' -and $dir.Parent.Name -eq 'Saves') { $dir = $dir.Parent }
    if ($dir.Name -in 'Saves','Server','db') { $dir = $dir.Parent }
    if (!$dir.Parent) { throw 'Выберите папку с данными Project Zomboid.' }
    return $dir.FullName
}

function Get-WorkshopFolders {
    $steam = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Valve\Steam' -Name SteamPath -ErrorAction SilentlyContinue
    if (!$steam) { return }
    $libraries = @(
        $steam
        $vdf = [IO.Path]::Combine($steam,'steamapps','libraryfolders.vdf')
        if ([IO.File]::Exists($vdf)) {
            foreach ($line in [IO.File]::ReadLines($vdf)) {
                if ($line -match '^\s*"path"\s+"(.+)"') { $Matches[1].Replace('\\','\') }
            }
        }
    )
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($library in $libraries) {
        $folder = [IO.Path]::GetFullPath([IO.Path]::Combine($library,'steamapps\workshop\content\108600'))
        if ($seen.Add($folder) -and [IO.Directory]::Exists($folder)) { $folder }
    }
}

function Get-ServerLists([string]$text) {
    $lists = @{}
    foreach ($field in 'WorkshopItems','Mods','Map') {
        $lines = [regex]::Matches($text,"(?im)^[ \t]*$field[ \t]*=([^\r\n]*)")
        if ($lines.Count -gt 1) { throw "Несколько строк $field в настройках сервера. Проверьте INI." }
        $lists[$field] = @(if ($lines.Count) {
            foreach ($item in $lines[0].Groups[1].Value.Split(';')) {
                $v = $item.Trim().TrimStart('\')
                if ($v) { $v }
            }
        })
    }
    foreach ($id in $lists.WorkshopItems) {
        if ($id -notmatch '^[1-9][0-9]{0,19}$') { throw 'Проверьте WorkshopItems в INI. Нужны номера Workshop через точку с запятой.' }
    }
    return $lists
}

function Get-ModCatalog([string[]]$folders,[string]$build) {
    $catalog = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $gameVersion = if ($build -eq '?') { [version]'42.9999' } else { [version]$build }
    foreach ($folder in $folders) {
        foreach ($package in [IO.DirectoryInfo]::new($folder).GetDirectories()) {
            if ($package.Name -notmatch '^[1-9]\d{0,19}$') { continue }
            $mods = [IO.Path]::Combine($package.FullName,'mods')
            if (![IO.Directory]::Exists($mods)) { continue }
            foreach ($mod in [IO.DirectoryInfo]::new($mods).GetDirectories()) {
                $files = @(
                    [IO.Path]::Combine($mod.FullName,'mod.info')
                    [IO.Path]::Combine($mod.FullName,'common','mod.info')
                    $versions = @{}
                    foreach ($variant in $mod.GetDirectories()) {
                        if ($variant.Name -notmatch '^\d{2}(\.\d{1,4}){0,2}$') { continue }
                        $v = if ($variant.Name -match '^\d+$') { [version]($variant.Name + '.0') } else { [version]$variant.Name }
                        if ($v.Major -eq $gameVersion.Major -and $v -le $gameVersion) {
                            $versions[$v] = [IO.Path]::Combine($variant.FullName,'mod.info')
                        }
                    }
                    foreach ($v in ($versions.Keys | Sort-Object)) { $versions[$v] }
                )
                foreach ($file in $files) {
                    if (![IO.File]::Exists($file)) { continue }
                    $id = ''
                    $requires = @()
                    foreach ($line in [IO.File]::ReadLines($file)) {
                        if ($line -match '^\s*id\s*=\s*(.+)$') { $id = $Matches[1].Trim().TrimStart('\') }
                        if ($line -match '^\s*require\s*=\s*(.+)$') {
                            $requires = @($Matches[1] -split '[,;]' | ForEach-Object { $_.Trim().TrimStart('\') } | Where-Object { $_ })
                        }
                    }
                    if (!$id) { continue }
                    if (!$catalog.ContainsKey($id)) { $catalog[$id] = @{} }
                    $catalog[$id][$package.Name] = $requires
                }
            }
        }
    }
    return $catalog
}

function Get-WorkshopAdditions($lists,[string]$build) {
    if (!$lists.Mods.Count) {
        if ($lists.WorkshopItems.Count) { Write-Host '    В INI есть WorkshopItems, но список Mods пуст. Проверьте профиль хоста.' -ForegroundColor Yellow }
        return ''
    }
    $catalog = Get-ModCatalog @(Get-WorkshopFolders) $build
    $pending = [Collections.Generic.Queue[string]]::new()
    foreach ($mod in $lists.Mods) { $pending.Enqueue($mod) }
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $extra = [Collections.Generic.List[string]]::new()
    $unknown = [Collections.Generic.List[string]]::new()
    while ($pending.Count) {
        $mod = $pending.Dequeue()
        if (!$seen.Add($mod)) { continue }
        if (!$catalog.ContainsKey($mod)) { $unknown.Add($mod); continue }
        $packages = @($catalog[$mod].Keys)
        $active = @($packages | Where-Object { $_ -in $lists.WorkshopItems })
        if ($active.Count) { $packages = $active }
        if ($packages.Count -ne 1) { $unknown.Add($mod); continue }
        $package = $packages[0]
        if ($package -notin $lists.WorkshopItems -and !$extra.Contains($package)) { $extra.Add($package) }
        foreach ($dep in $catalog[$mod][$package]) { $pending.Enqueue($dep) }
    }
    if ($unknown.Count) {
        Write-Host "    Не удалось однозначно определить Workshop ID для $($unknown.Count) модов." -ForegroundColor Yellow
        Write-Host ('    ' + (($unknown | Select-Object -First 8) -join ', '))
        Write-Host '    Исходные WorkshopItems сохраняются. Локальные моды устанавливаются отдельно.' -ForegroundColor Yellow
    }
    if ($extra.Count) { Write-Host "    В копию профиля добавлю номеров Workshop — $($extra.Count)." -ForegroundColor Cyan }
    return ($extra -join ';')
}

function Show-WorkshopPlan($lists) {
    $folders = @(Get-WorkshopFolders)
    $missing = @(foreach ($id in $lists.WorkshopItems) {
        $installed = $false
        foreach ($dir in $folders) {
            if ([IO.Directory]::Exists([IO.Path]::Combine($dir,$id,'mods'))) { $installed = $true; break }
        }
        if (!$installed) { $id }
    })
    Write-Host "    Модов в профиле — $($lists.Mods.Count). Workshop — $($lists.WorkshopItems.Count), нет на диске — $($missing.Count)."
    if ($lists.WorkshopItems.Count) {
        Write-Host '    При старте через Host игра запросит загрузку и обновления у Steam.' -ForegroundColor Cyan
        if ($missing.Count) { Write-Host ('    Ожидают загрузки — ' + (($missing | Select-Object -First 10) -join ', ')) }
        if (!$lists.Mods.Count) { Write-Host '    Список Mods пуст. Проверьте, какие моды были включены у хоста.' -ForegroundColor Yellow }
    } elseif ($lists.Mods.Count) {
        Write-Host '    У модов нет номеров Workshop. Не запускайте мир до установки этих модов.' -ForegroundColor Yellow
    }
}

function Export-World {
    Write-Host '    01  /  СОЗДАТЬ ZIP' -ForegroundColor Yellow
    $mp = [IO.Path]::Combine($root, 'Saves', 'Multiplayer')
    $info = Get-SaveInfo $root 'Папка'
    $worlds = $info.Worlds
    if (!$worlds.Count) {
        Write-Host '    Серверные миры не найдены.' -ForegroundColor Yellow
        Write-Host "    Ищу $mp\<имя> и Server\<имя>.ini"
        if ($info.Clients) { Write-Host '    Папки *_player содержат локальные данные игрока.' }
        if ($info.Unmatched) { Write-Host "    Папок мира без соответствующего Server\<имя>.ini — $($info.Unmatched)" }
        Write-Host '    Запустите BAT у владельца мира или смените папку в главном меню.'
        return
    }
    Write-Host "    $mp"
    for ($i=0; $i -lt $worlds.Count; $i++) {
        $dbStatus = if ([IO.File]::Exists("$root\db\$($worlds[$i].Name).db")) { 'есть' } else { 'нет' }
        Write-Host ('    [{0}]  {1}    {2:dd.MM.yyyy HH:mm}    .ini есть, .db {3}' -f ($i+1),$worlds[$i].Name,$worlds[$i].LastWriteTime,$dbStatus)
    }
    $choice = Read-Answer 'Номер мира, Enter — первый, 0 — назад'
    if ($choice -eq '0') { return 'menu' }
    if (!$choice) { $choice = '1' }
    if ($choice -notmatch '^[1-9][0-9]*$' -or [int]$choice -gt $worlds.Count) { throw 'Нет такого номера.' }
    $world = $worlds[[int]$choice-1]
    $name = $world.Name
    Write-Host '    Важно! ZIP сохранит текущее состояние мира. Не используйте Soft Reset.'
    $label = if ($name.Length -le 60) { $name } else { 'world' }
    $archive = [IO.Path]::Combine($toolDir, ('PZ_MP_{0}_{1:yyyy-MM-dd_HH-mm-ss}.zip' -f $label,(Get-Date)))
    Assert-GameClosed
    Initialize-Transfer
    $players = [LoxPlayers]::Read($root,$name)
    Write-Host "    Сетевых персонажей в players.db — $($players.Count)."
    if (@($players | Where-Object { !$_.SteamId -or $_.SteamId -eq '0' }).Count) {
        Write-Host '    У части записей нет SteamID. Для них автопроверка при установке невозможна.' -ForegroundColor Yellow
    }
    $build = Get-GameBuild
    $lists = Get-ServerLists ([IO.File]::ReadAllText("$root\Server\$name.ini"))
    Write-Host "    В профиле модов — $($lists.Mods.Count), номеров Workshop — $($lists.WorkshopItems.Count)."
    $extra = Get-WorkshopAdditions $lists $build
    Write-Host "    Упаковываю «$name»..." -ForegroundColor Cyan
    $chunks = [LoxSave]::Export($root,$name,$build,$archive,$extra)
    Write-Host
    Write-Host "    ZIP создан и проверен ($(Format-Size ([IO.FileInfo]::new($archive).Length)))." -ForegroundColor Green
    Write-Host "    Участков карты — $chunks. Файлы мира совпали с оригиналом." -ForegroundColor Green
    Write-Host "    $archive"
    Write-Host '    Передайте ZIP и этот BAT новому хосту. На втором ПК выберите 2.'
    Write-Host '    В ZIP могут быть пароли сервера. Передавайте архив только доверенному человеку.' -ForegroundColor Yellow
}

function Select-Archive {
    $files = @(Get-ChildItem -LiteralPath $toolDir -File -Filter '*.zip' | Sort-Object LastWriteTime -Descending)
    for ($i=0; $i -lt $files.Count; $i++) {
        Write-Host ('    [{0}]  {1}  ({2})' -f ($i+1),$files[$i].Name,(Format-Size $files[$i].Length))
    }
    if (!$files.Count) { Write-Host '    Рядом с BAT нет архивов. Выберите ZIP через обзор или вставьте путь.' }
    Write-Host '    Можно перетащить ZIP в окно или ввести его полный путь.'
    $answer = Read-Answer 'Номер или путь, Enter — обзор, 0 — назад'
    if ($answer -eq '0') { return }
    if (!$answer) { return Select-Location $false }
    if ($answer -match '^[1-9][0-9]*$') {
        if ([int]$answer -gt $files.Count) { throw 'Нет такого номера.' }
        return $files[[int]$answer-1].FullName
    }
    return $answer
}

function Import-World([string]$path) {
    Write-Host '    02  /  УСТАНОВИТЬ МИР' -ForegroundColor Yellow
    if (!$path) { $path = Select-Archive }
    if (!$path) { return 'menu' }
    if (![IO.File]::Exists($path) -or [IO.Path]::GetExtension($path) -ne '.zip') { throw 'Выберите существующий ZIP-файл.' }
    Initialize-Transfer
    $save = [LoxSave]::new($path)
    try {
        $localBuild = Get-GameBuild
        [string[]]$old = $save.Conflicts($root)
        Write-Host
        Write-Host "    Мир       $($save.Name)" -ForegroundColor Green
        Write-Host "    Файлов    $($save.Count)  /  $(Format-Size $save.Bytes)"
        Write-Host "    Карта     участков — $($save.MapChunks)"
        Write-Host "    Папка     $root"
        Write-Host "    Версия    у хоста $($save.Build)  /  на этом ПК $localBuild"
        $lists = Get-ServerLists ($save.Settings())
        Show-WorkshopPlan $lists
        if ($save.Build -ne '?' -and $localBuild -ne '?' -and $save.Build -ne $localBuild) {
            Write-Host '    Версии игры различаются. Проверьте совместимость перед запуском.' -ForegroundColor Yellow
        }
        if (!$save.HasPlayers) { throw 'В архиве отсутствует players.db. Перенос без персонажей остановлен.' }
        $account = Get-CurrentSteamPlayer
        Write-Host "    Новый хост в Steam — $($account.Nick)" -ForegroundColor Cyan
        Write-Host '    Убедитесь, что это ваш прежний ник. Привязки персонажей останутся прежними.'
        if (!$save.HasDb) { Write-Host '    У хоста нет отдельной базы учётных записей сервера.' -ForegroundColor Yellow }
        if ($old.Count) {
            Write-Host '    Уже есть данные с таким именем. Перед заменой они перейдут' -ForegroundColor Yellow
            Write-Host "    в $root\LOX_Backups\ (в том числе файлы, которых нет в ZIP)." -ForegroundColor Yellow
            foreach ($part in $old) { Write-Host "      $part" }
        }
        Write-Host '    Используйте ZIP только от доверенного хоста. Он содержит настройки и Lua.'
        $ok = Read-Answer 'Установить мир? 1 — да, Enter — отмена'
        if ($ok -notin '1','д','да','y','yes') { Write-Host '    Установка отменена.'; return }
        Assert-GameClosed
        Write-Host '    Распаковываю и проверяю файлы...' -ForegroundColor Cyan
        $backup = $save.Install($root,$old,{ param($records) Assert-PlayerIdentity $records $account })
        Write-Host
        Write-Host '    Мир установлен. Проверка SHA-256 пройдена.' -ForegroundColor Green
        Write-Host "    Проверено участков карты — $($save.MapChunks). Все файлы совпали с ZIP." -ForegroundColor Green
        if ($backup) { Write-Host "    Предыдущая версия сохранена в $backup" }
        Write-Host "    В Project Zomboid выберите Host (Хост) → $($save.Name) → Старт."
        Write-Host '    Оба игрока должны войти со своими прежними аккаунтами и никами Steam.'
        Write-Host '    Не нажимайте «Мягкий сброс». Сверьте версию игры с прежним хостом.'
        if ($lists.Mods.Count -or $lists.WorkshopItems.Count) {
            Write-Host '    Дождитесь загрузки Workshop. При ошибке мода остановите запуск.'
            Write-Host '    Порядок Mods и Map сохранён. Локальные моды Steam не скачивает.'
        }
    } finally { $save.Dispose() }
}

function Compare-World {
    Write-Host '    04  /  СВЕРКА КАРТЫ С ZIP   ·   ТОЛЬКО ЧТЕНИЕ' -ForegroundColor Yellow
    Write-Host '    Для точной сверки закройте игру. Файлы не изменятся.'
    $path = Select-Archive
    if (!$path) { return 'menu' }
    Initialize-Transfer
    $save = [LoxSave]::new($path)
    try {
        $worldPath = [IO.Path]::Combine($root,'Saves','Multiplayer',$save.Name)
        Write-Host "    Мир из ZIP — $($save.Name). Папка для сверки"
        Write-Host "    $worldPath"
        if (![IO.Directory]::Exists($worldPath)) {
            Write-Host '    Такой мир здесь не найден. Проверьте папку в пункте 3 и имя в Host.' -ForegroundColor Yellow
        }
        Write-Host '    Можно указать координаты ящика в клетках мира, например 10625 9450.'
        $xy = Read-Answer 'X Y или Enter для общей проверки'
        if ($xy) {
            if ($xy -notmatch '^(-?\d{1,8})[ ,;]+(-?\d{1,8})$') { throw 'Нужны две целые координаты X и Y.' }
            $xy = $Matches[1] + ',' + $Matches[2]
        }
        Write-Host '    Проверяю ZIP и сравниваю участки карты...' -ForegroundColor Cyan
        $report = $save.CompareMap($root,$xy)
        Write-Host
        Write-Host "    Последняя запись участка в архиве — $($report.Latest.ToString('dd.MM.yyyy HH:mm:ss'))"
        Write-Host "    Совпало — $($report.Same) / $($save.MapChunks). Изменилось — $($report.Changed)."
        Write-Host "    Нет на диске — $($report.Missing). Только на диске — $($report.Extra)."
        if ($report.FirstMissing) { Write-Host "    Пример отсутствующего участка — $($report.FirstMissing)" -ForegroundColor Yellow }
        if ($report.FirstChanged) { Write-Host "    Пример изменённого участка — $($report.FirstChanged)" }
        if ($xy) {
            if ($report.Area) { Write-Host "    Ваш участок $($report.AreaPath) — $($report.Area)." -ForegroundColor Cyan }
            else { Write-Host '    Этого участка в ZIP нет. Проверьте координаты и более раннюю копию хоста.' -ForegroundColor Yellow }
        }
        $lists = Get-ServerLists ($save.Settings())
        Show-WorkshopPlan $lists
        $profile = [IO.Path]::Combine($root,'Server',($save.Name + '.ini'))
        if ([IO.File]::Exists($profile)) {
            $local = Get-ServerLists ([IO.File]::ReadAllText($profile))
            foreach ($field in 'Map','Mods','WorkshopItems') {
                if (($lists[$field] -join ';') -cne ($local[$field] -join ';')) {
                    Write-Host "    В настройках отличается $field. Проверьте состав и порядок." -ForegroundColor Yellow
                }
            }
        } else { Write-Host '    Отсутствует INI сервера из архива.' -ForegroundColor Yellow }
        $localBuild = Get-GameBuild
        Write-Host "    Версия у хоста — $($save.Build). Здесь — $localBuild."
        Write-Host '    После запуска мира файлы могут меняться. Это не доказывает потерю вещей.'
        Write-Host '    Если лут исходный, не перезаписывайте старый ZIP. Сверьте его с миром'
        Write-Host '    игрока 1 и проверьте его резервные копии до сброса. Не делайте Soft Reset.'
    } finally { $save.Dispose() }
}

# LOX-MENU
Write-Host "    LOX REMASTERED $loxVersion   /   Проверка обновлений..." -ForegroundColor Cyan
$updateStatus = Update-Lox
$drop = $env:LOX_DROP
:menu while ($true) {
    Show-Logo
    $locations = @(if ($manualRoot) { Get-SaveInfo $manualRoot 'Выбрано вручную' } else { Find-SaveRoots })
    $root = $defaultRoot
    if (!$locations.Count) {
        Write-Host '    В типовых папках данных игры пока нет. Продолжу поиск при переносе.'
    } elseif ($locations.Count -eq 1) {
        $root = $locations[0].Path
        Show-SaveInfo $locations[0]
    } else {
        Write-Host "    Найдено папок с данными игры — $($locations.Count). Выберите нужную при переносе."
        foreach ($item in $locations) { Write-Host "    $($item.Path)  /  миров хоста — $($item.Worlds.Count)" }
    }
    Write-Host
    if ($drop) {
        $action = '2'
    } else {
        Write-Host '    [1]  Создать ZIP         На ПК владельца мира' -ForegroundColor Green
        Write-Host '    [2]  Установить из ZIP   На ПК нового хоста' -ForegroundColor Green
        Write-Host
        Write-Host '    [3]  Найти папки на дисках или указать путь'
        Write-Host '    [4]  Сверить карту и моды с ZIP по координатам базы'
        Write-Host '    [0]  Выход'
        Write-Host
        $action = Read-Answer 'Выбор'
    }
    Write-Host
    try {
        if ($action -in '1','2','4') {
            $exporting = $action -eq '1'
            $available = @($locations | Where-Object { !$exporting -or $_.Worlds.Count })
            if (!$available.Count -and !$manualRoot) {
                $locations = @(Find-SaveRoots -Scan)
                $available = @($locations | Where-Object { !$exporting -or $_.Worlds.Count })
            }
            if ($available.Count) {
                $root = Select-SaveRoot $available
                if (!$root) { $drop = $null; continue menu }
            } elseif ($exporting -and $locations.Count) {
                $root = $locations[0].Path
            } elseif ($action -eq '2') {
                Write-Host "    Данные игры не найдены. При установке создам $root" -ForegroundColor Yellow
            }
        }
        switch ($action) {
            '1' { if ((Export-World) -eq 'menu') { continue menu } }
            '2' { if ((Import-World $drop) -eq 'menu') { continue menu } }
            '3' { $manualRoot = Select-GameRoot; continue menu }
            '4' { if ((Compare-World) -eq 'menu') { continue menu } }
            '0' { exit 0 }
            default { Write-Host '    Введите номер пункта меню.' -ForegroundColor Yellow }
        }
    } catch {
        Write-Host
        Write-Host ('    Ошибка. ' + $_.Exception.GetBaseException().Message) -ForegroundColor Red
    }
    $drop = $null
    Write-Host
    if ((Read-Answer 'Enter — в меню, 0 — выход') -eq '0') { exit 0 }
}
