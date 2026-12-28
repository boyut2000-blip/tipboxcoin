// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

interface IFabrika {
    function sahip() external view returns (address);
}

/// Her havuzun kendi cuzdan adresi. Buraya gonderilen TIPX dogrudan havuza bahsis olur;
/// boylece misafir, herhangi bir cuzdandan kare kodu okutup gonderebilir.
contract HavuzAdresi {
    BahsisHavuzu private immutable kasa;
    uint256 private immutable no;

    constructor(uint256 id) {
        kasa = BahsisHavuzu(payable(msg.sender));
        no = id;
    }

    receive() external payable {
        kasa.adresten{value: msg.value}(no, msg.sender);
    }
}

/// TipBoxCoin bahsis havuzlari. Adresi 0x...7300, ag kurulurken zincire yazilir.
///
/// Ilke: esitlik. Bir havuza gelen bahsis, o anda calisan HERKESE esit yazilir; garson, asci,
/// bulasikci, temizlikci, bahcivan ayrimi yoktur ve oran degistirilemez.
///  - Pay, bahsisin geldigi an hesaplanir: yeni gelen eski bahsisten almaz, ayrilan hak ettigini kaybetmez.
///  - Her 15 gunde bir birikenler dagitilir. dagit() cagrisini herkes yapabilir, yonetici engelleyemez.
///  - Yonetici personel ekler ve cikarir; havuzdaki paraya dokunamaz, geri cekemez.
contract BahsisHavuzu {
    uint256 public constant DONEM = 15 days;
    address private constant FABRIKA = 0x0000000000000000000000000000000000007200;

    struct Havuz {
        address yonetici;
        bool onayli; // ag yonetimi isletmeyi dogruladi
        bool kapali; // yeni bahsis almiyor
        bool dagitiliyor;
        address adres; // havuzun cuzdan adresi
        uint64 donemBasi;
        uint32 aktif; // calisan sayisi
        string ad;
        string yer;
        uint256 pay; // kisi basi toplam birikim
        uint256 hedef; // son kapanan donemin kisi basi birikimi
        uint256 artik; // esit bolunemeyen birkac alt birim, sonraki bahsise eklenir
        uint256 toplam;
        uint256 dagitilan;
        uint256 sira; // dagitim surerken kalan kisi
        uint256 donemOdenen;
        address yeniYonetici;
    }

    struct Kisi {
        uint256 son; // payin bu degerine kadar hesabi goruldu
        uint256 biriken;
        uint64 giris;
        bool aktif;
        bool listede;
    }

    uint256 public adet;
    mapping(uint256 => Havuz) private _havuz;
    mapping(uint256 => address[]) private _liste;
    mapping(uint256 => mapping(address => Kisi)) private _kisi;
    mapping(uint256 => mapping(address => bool)) public yetkili; // insan kaynaklari gibi yardimcilar
    mapping(address => uint256[]) private _yonettigi;
    mapping(address => uint256[]) private _calistigi;
    mapping(address => uint256) public alacak; // gonderilemeyen pay burada bekler

    event HavuzAcildi(uint256 indexed id, address indexed yonetici, address adres, string ad, string yer);
    event BahsisGeldi(uint256 indexed id, address indexed gonderen, uint256 miktar, uint256 kisi, string mesaj);
    event PersonelDegisti(uint256 indexed id, address indexed kisi, bool aktif);
    event Odendi(uint256 indexed id, address indexed kisi, uint256 miktar);
    event DonemBitti(uint256 indexed id, uint256 miktar);
    event DurumDegisti(uint256 indexed id, bool onayli, bool kapali);
    event YetkiDegisti(uint256 indexed id, address indexed kim, bool yetki);
    event YoneticiDegisti(uint256 indexed id, address indexed yeni);

    modifier yonetim(uint256 id) {
        require(msg.sender == _havuz[id].yonetici || yetkili[id][msg.sender], "yetkin yok");
        _;
    }
    modifier yalnizYonetici(uint256 id) {
        require(msg.sender == _havuz[id].yonetici, "yalnizca yonetici");
        _;
    }

    // ------------------------------- isletme -------------------------------

    function havuzAc(string calldata ad, string calldata yer) external returns (uint256 id) {
        require(bytes(ad).length > 0 && bytes(ad).length <= 80 && bytes(yer).length <= 80, "ad ya da yer uzun");
        id = ++adet;
        Havuz storage h = _havuz[id];
        h.yonetici = msg.sender;
        h.ad = ad;
        h.yer = yer;
        h.donemBasi = uint64(block.timestamp);
        h.adres = address(new HavuzAdresi(id));
        _yonettigi[msg.sender].push(id);
        emit HavuzAcildi(id, msg.sender, h.adres, ad, yer);
    }

    function personelEkle(uint256 id, address[] calldata l) external yonetim(id) {
        Havuz storage h = _havuz[id];
        for (uint256 i; i < l.length; i++) {
            address a = l[i];
            Kisi storage k = _kisi[id][a];
            require(a != address(0) && a.code.length == 0, "adres kisi cuzdani degil");
            require(!k.aktif, "personel zaten ekli");
            k.aktif = true;
            k.son = h.pay;
            k.giris = uint64(block.timestamp);
            if (!k.listede) {
                k.listede = true;
                _liste[id].push(a);
                _calistigi[a].push(id);
            }
            emit PersonelDegisti(id, a, true);
        }
        h.aktif += uint32(l.length);
    }

    function personelCikar(uint256 id, address[] calldata l) external yonetim(id) {
        for (uint256 i; i < l.length; i++) _cikar(id, l[i]);
    }

    /// Kisi kendi istegiyle de ayrilabilir.
    function ayril(uint256 id) external {
        _cikar(id, msg.sender);
    }

    function _cikar(uint256 id, address a) private {
        Havuz storage h = _havuz[id];
        Kisi storage k = _kisi[id][a];
        require(k.aktif, "personel ekli degil");
        k.biriken += h.pay - k.son; // hak ettigi, sonraki dagitimda odenir
        k.son = h.pay;
        k.aktif = false;
        h.aktif--;
        emit PersonelDegisti(id, a, false);
    }

    function kapat(uint256 id, bool kapali) external yalnizYonetici(id) {
        _havuz[id].kapali = kapali;
        emit DurumDegisti(id, _havuz[id].onayli, kapali);
    }

    function yetkiVer(uint256 id, address kim, bool yetki) external yalnizYonetici(id) {
        yetkili[id][kim] = yetki;
        emit YetkiDegisti(id, kim, yetki);
    }

    function devret(uint256 id, address yeni) external yalnizYonetici(id) {
        _havuz[id].yeniYonetici = yeni;
    }

    function devral(uint256 id) external {
        Havuz storage h = _havuz[id];
        require(msg.sender == h.yeniYonetici && msg.sender != address(0), "devir yok");
        h.yonetici = msg.sender;
        h.yeniYonetici = address(0);
        _yonettigi[msg.sender].push(id);
        emit YoneticiDegisti(id, msg.sender);
    }

    /// Ag yonetimi, gercek oldugunu gordugu isletmeyi onaylar. Onay, paraya erisim vermez.
    function onayla(uint256 id, bool onay) external {
        require(msg.sender == IFabrika(FABRIKA).sahip(), "yalnizca ag yonetimi");
        require(_havuz[id].yonetici != address(0), "havuz yok");
        _havuz[id].onayli = onay;
        emit DurumDegisti(id, onay, _havuz[id].kapali);
    }

    // -------------------------------- bahsis --------------------------------

    function bahsis(uint256 id, string calldata mesaj) external payable {
        require(bytes(mesaj).length <= 280, "mesaj cok uzun");
        _bahsis(id, msg.sender, mesaj);
    }

    function adresten(uint256 id, address gonderen) external payable {
        require(msg.sender == _havuz[id].adres, "yalnizca havuz adresi");
        _bahsis(id, gonderen, "");
    }

    function _bahsis(uint256 id, address gonderen, string memory mesaj) private {
        Havuz storage h = _havuz[id];
        require(h.yonetici != address(0) && !h.kapali, "havuz yok ya da kapali");
        require(h.aktif > 0, "havuzda personel yok");
        if (!h.dagitiliyor && h.pay == h.hedef && block.timestamp >= h.donemBasi + DONEM) {
            // bos gecen donemleri atla ki ilk bahsis hemen dagitilmasin
            h.donemBasi += uint64((block.timestamp - h.donemBasi) / DONEM * DONEM);
        }
        uint256 m = msg.value + h.artik;
        uint256 p = m / h.aktif;
        require(msg.value > 0 && p > 0, "miktar cok kucuk");
        h.pay += p;
        h.artik = m - p * h.aktif;
        h.toplam += msg.value;
        emit BahsisGeldi(id, gonderen, msg.value, h.aktif, mesaj);
    }

    // -------------------------------- dagitim --------------------------------

    function dagitilabilir(uint256 id) public view returns (bool) {
        Havuz storage h = _havuz[id];
        return h.dagitiliyor || (h.pay > h.hedef && block.timestamp >= h.donemBasi + DONEM);
    }

    /// Zamani gelen dagitimi baslatir ya da surdurur; tek cagrida en cok n kisiye oder.
    function dagit(uint256 id, uint256 n) external {
        require(n > 0 && dagitilabilir(id), "dagitim zamani gelmedi");
        Havuz storage h = _havuz[id];
        address[] storage l = _liste[id];
        if (!h.dagitiliyor) {
            h.dagitiliyor = true;
            h.hedef = h.pay;
            h.donemBasi += uint64((block.timestamp - h.donemBasi) / DONEM * DONEM);
            h.sira = l.length;
            h.donemOdenen = 0;
        }
        uint256 odenen;
        uint256 i = h.sira;
        uint256 son = i > n ? i - n : 0;
        h.sira = son; // odemelerden once yazilir, tekrar giris ise yaramaz
        bool bitti = son == 0;
        if (bitti) h.dagitiliyor = false;
        while (i > son) {
            i--;
            address a = l[i];
            Kisi storage k = _kisi[id][a];
            uint256 m = k.biriken;
            k.biriken = 0;
            if (k.aktif) {
                if (h.hedef > k.son) {
                    m += h.hedef - k.son;
                    k.son = h.hedef;
                }
            } else {
                k.listede = false; // ayrilan kisi son odemesini aldi
                l[i] = l[l.length - 1];
                l.pop();
            }
            if (m > 0) {
                odenen += m;
                emit Odendi(id, a, m);
                (bool ok, ) = a.call{value: m, gas: 10_000}("");
                if (!ok) alacak[a] += m;
            }
        }
        h.dagitilan += odenen;
        h.donemOdenen += odenen;
        if (bitti) emit DonemBitti(id, h.donemOdenen);
    }

    function alacakCek() external {
        uint256 m = alacak[msg.sender];
        require(m > 0, "alacak yok");
        alacak[msg.sender] = 0;
        (bool ok, ) = msg.sender.call{value: m}("");
        require(ok, "gonderim basarisiz");
    }

    // --------------------------------- okuma ---------------------------------

    function havuz(uint256 id) external view returns (Havuz memory) {
        return _havuz[id];
    }

    function kazanc(uint256 id, address a) public view returns (uint256) {
        Kisi storage k = _kisi[id][a];
        return k.biriken + (k.aktif ? _havuz[id].pay - k.son : 0);
    }

    function personel(uint256 id, uint256 bas, uint256 n)
        external
        view
        returns (address[] memory a, uint256[] memory m, bool[] memory aktif)
    {
        address[] storage l = _liste[id];
        uint256 son = bas + n > l.length ? l.length : bas + n;
        uint256 c = son > bas ? son - bas : 0;
        a = new address[](c);
        m = new uint256[](c);
        aktif = new bool[](c);
        for (uint256 i; i < c; i++) {
            a[i] = l[bas + i];
            m[i] = kazanc(id, a[i]);
            aktif[i] = _kisi[id][a[i]].aktif;
        }
    }

    function yonettigi(address a) external view returns (uint256[] memory) {
        return _yonettigi[a];
    }

    function calistigi(address a) external view returns (uint256[] memory) {
        return _calistigi[a];
    }
}
