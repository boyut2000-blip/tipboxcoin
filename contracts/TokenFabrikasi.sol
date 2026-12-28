// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC20Burnable} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Burnable.sol";

/// Sabit arzli standart ERC-20. Sonradan basim, dondurma ya da gizli yetki yoktur.
contract TipBoxToken is ERC20, ERC20Burnable {
    constructor(string memory ad, string memory sembol, address alici, uint256 a, address proje, uint256 b)
        ERC20(ad, sembol)
    {
        if (a > 0) _mint(alici, a);
        if (b > 0) _mint(proje, b);
    }
}

/// Token basimi ve kontrat yukleme izni. Adresi 0x...7200, sahibi ag kurulurken genesis dosyasina yazilir.
/// DIKKAT: ag kurallari (core/tipbox_izin.go) 0. ve 1. depolama yuvalarini okur; sirayi degistirme.
contract TokenFabrikasi {
    address public sahip; // yuva 0
    mapping(address => bool) public izinli; // yuva 1: sahip disinda kontrat yukleyebilenler
    address public yeniSahip;
    address[] public tokenler;
    mapping(address => bool) public onayli;

    event TokenOlustu(address indexed token, address indexed alici, string site, string aciklama);
    event LogoDegisti(address indexed token, bytes logo);
    event IzinDegisti(address indexed kim, bool izin);
    event SahipDegisti(address indexed eski, address indexed yeni);

    modifier yalnizSahip() {
        require(msg.sender == sahip, "yalnizca ag yonetimi");
        _;
    }

    struct Basim {
        string ad;
        string sembol;
        address alici;
        uint256 aliciPayi;
        uint256 projePayi;
        string site;
        string aciklama;
        bytes logo;
    }

    function olustur(Basim calldata b) external yalnizSahip returns (address token) {
        require(bytes(b.ad).length > 0 && bytes(b.ad).length <= 50, "ad 1-50 bayt olmali");
        require(bytes(b.sembol).length > 0 && bytes(b.sembol).length <= 11, "sembol 1-11 bayt olmali");
        require(bytes(b.site).length <= 200 && bytes(b.aciklama).length <= 600, "metin cok uzun");
        require(b.alici != address(0) && b.aliciPayi + b.projePayi > 0, "alici ya da adet eksik");
        token = address(new TipBoxToken(b.ad, b.sembol, b.alici, b.aliciPayi, msg.sender, b.projePayi));
        tokenler.push(token);
        onayli[token] = true;
        emit TokenOlustu(token, b.alici, b.site, b.aciklama);
        _logo(token, b.logo);
    }

    function logoDegistir(address token, bytes calldata logo) external yalnizSahip {
        require(onayli[token], "bu token buradan basilmadi");
        _logo(token, logo);
    }

    function _logo(address token, bytes calldata logo) private {
        require(logo.length > 0 && logo.length <= 24576, "logo en cok 24 KB");
        emit LogoDegisti(token, logo);
    }

    function izinVer(address kim, bool izin) external yalnizSahip {
        izinli[kim] = izin;
        emit IzinDegisti(kim, izin);
    }

    /// Yetki devri iki adimlidir: yeni adres kabul etmeden degismez.
    function sahipDevret(address yeni) external yalnizSahip {
        yeniSahip = yeni;
    }

    function sahipligiAl() external {
        require(msg.sender == yeniSahip && msg.sender != address(0), "devir yok");
        emit SahipDegisti(sahip, msg.sender);
        sahip = msg.sender;
        yeniSahip = address(0);
    }

    function adet() external view returns (uint256) {
        return tokenler.length;
    }
}
