# Del 2 av 2 – Signal-sessioner och krypterad meddelandekärna

## Implementerat i denna utvecklingsgren
- Adapter för libsignals SessionStore, IdentityKeyStore, PreKeyStore, SignedPreKeyStore, KyberPreKeyStore och SenderKeyStore med plattformens säkra lagring.
- SessionBuilder-integration för PQXDH med autentiserad PreKeyBundle som indata.
- SessionCipher-integration för Double Ratchet-kryptering och dekryptering.
- Låsning per mottagaradress så att parallella meddelanden inte avancerar samma ratchet från samma tillstånd.
- Versionerat transportkuvert som bevarar skillnaden mellan Signal- och pre-key-meddelanden.
- Tester för kuvertets serialisering och validering.

## Viktiga begränsningar innan detta får kallas färdigt
- Store-adaptern är ett första integrationssteg. FlutterSecureStorage-kallbackar är inte bevis på transaktionssäker ratchetlagring eller rollback-skydd. Appen måste byta till en verifierad durable SQLCipher/SQLite-lösning med FULL-synkronisering och återställningsmarkör innan riktiga samtal används.
- Nuvarande pre-key-manager skapar nycklar lokalt, men nyckelpublicering/hämtning från en autentiserad katalog är inte inkopplad.
- Konversationsskärmen använder fortfarande lokal SharedPreferences och skickar inte krypterade envelopes till reläservern.
- Identitetsbyte avvisas genom trust-on-first-use, men UI för säkerhetsnummer/QR och explicit verifiering saknas.
- Två fysiska enheter, omstart, duplicerade meddelanden, offline/online och återställningsscenarier måste testas.
- Reläservern och klienten måste anslutas med autentisering innan APK kan beskrivas som komplett.

## Säkerhetsnotering
Skicka inte riktiga privata meddelanden via denna gren. Koden utgör en utvecklingsintegration, inte en granskad produktionsklar E2EE-klient. Libsignals krav på durable writes och serialisering per adress måste uppfyllas före release.
