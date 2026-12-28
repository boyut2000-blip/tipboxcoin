// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {MessageHashUtils} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";

/// Bahsis ve hediye linki sozlesmesi. Genesis blogunda hazir gelir, sahibi yoktur.
contract TipBox {
    using SafeERC20 for IERC20;

    struct Hediye {
        address gonderen;
        uint96 miktar;
        uint64 sonTarih; // bu tarihten sonra gonderen geri alabilir
    }

    uint256 public constant HEDIYE_SURESI = 7 days;
    uint256 public constant EN_UZUN_MESAJ = 280;

    /// anahtar: hediye linkindeki tek kullanimlik anahtarin adresi
    mapping(address => Hediye) public hediyeler;

    /// token = address(0) ise TIPBOX coin
    event Bahsis(address indexed gonderen, address indexed alici, address indexed token,
                 uint256 miktar, string mesaj);
    event HediyeOlustu(address indexed gonderen, address indexed anahtar, uint256 miktar, string mesaj);
    event HediyeAlindi(address indexed anahtar, address indexed alici, uint256 miktar);
    event HediyeIptal(address indexed anahtar, uint256 miktar);

    modifier mesajKontrol(string calldata mesaj) {
        require(bytes(mesaj).length <= EN_UZUN_MESAJ, "mesaj cok uzun");
        _;
    }

    function bahsis(address alici, string calldata mesaj) external payable mesajKontrol(mesaj) {
        require(msg.value > 0, "miktar sifir");
        require(alici != address(0) && alici != address(this), "alici gecersiz");
        emit Bahsis(msg.sender, alici, address(0), msg.value, mesaj);
        _gonder(alici, msg.value);
    }

    function tokenBahsis(address token, address alici, uint256 miktar, string calldata mesaj)
        external mesajKontrol(mesaj)
    {
        require(token.code.length > 0, "token yok");
        require(miktar > 0, "miktar sifir");
        require(alici != address(0) && alici != address(this), "alici gecersiz");
        emit Bahsis(msg.sender, alici, token, miktar, mesaj);
        IERC20(token).safeTransferFrom(msg.sender, alici, miktar);
    }

    function hediyeOlustur(address anahtar, string calldata mesaj) external payable mesajKontrol(mesaj) {
        require(msg.value > 0 && msg.value <= type(uint96).max, "miktar gecersiz");
        require(anahtar != address(0) && hediyeler[anahtar].gonderen == address(0), "anahtar kullanilmis");
        hediyeler[anahtar] = Hediye(msg.sender, uint96(msg.value), uint64(block.timestamp + HEDIYE_SURESI));
        emit HediyeOlustu(msg.sender, anahtar, msg.value, mesaj);
    }

    /// Imza alici adresine baglidir; islemi goren baska biri hediyeyi kapamaz.
    function hediyeAl(address anahtar, address alici, bytes calldata imza) external {
        uint256 miktar = hediyeler[anahtar].miktar;
        require(miktar > 0, "hediye yok ya da alinmis");
        require(alici != address(0) && alici != address(this), "alici gecersiz");
        bytes32 ozet = MessageHashUtils.toEthSignedMessageHash(
            keccak256(abi.encode(block.chainid, address(this), alici)));
        require(ECDSA.recoverCalldata(ozet, imza) == anahtar, "imza gecersiz");
        hediyeler[anahtar].miktar = 0;
        emit HediyeAlindi(anahtar, alici, miktar);
        _gonder(alici, miktar);
    }

    function hediyeIptal(address anahtar) external {
        Hediye memory h = hediyeler[anahtar];
        require(h.gonderen == msg.sender, "hediye senin degil");
        require(h.miktar > 0, "hediye yok ya da alinmis");
        require(block.timestamp > h.sonTarih, "sure dolmadi");
        hediyeler[anahtar].miktar = 0;
        emit HediyeIptal(anahtar, h.miktar);
        _gonder(msg.sender, h.miktar);
    }

    function _gonder(address alici, uint256 miktar) private {
        (bool ok, ) = alici.call{value: miktar}("");
        require(ok, "gonderim basarisiz");
    }
}
