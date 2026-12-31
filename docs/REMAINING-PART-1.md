# Återstående arbete – del 1 av 2: Signal-nyckelmaterial

Den här fasen bygger lokal Signal-nyckelprovisionering ovanpå den befintliga identiteten.

## Implementerat i denna fas
- Skapar en pool med 100 engångs-förnycklar.
- Skapar en signerad förnyckel och en post-kvantnyckel (Kyber).
- Signerar publika förnycklar med enhetens långsiktiga Signal-identitet.
- Lagrar serialiserade privata nyckelposter i plattformens säkra lagring.
- Skriver det publika manifestet sist, så ett avbrutet skapande inte publicerar en ofullständig pool.
- Exporterar endast publik nyckelinformation; privata nyckelposter lämnar inte säker lagring.
- Tester för ID-intervall och appens startsida.

## Kvar till del 2 av 2
- Implementera alla sex beständiga Signal-store-gränssnitt med transaktionssäker lagring.
- Bygga och återställa sessioner med PQXDH/Double Ratchet.
- Kryptera och dekryptera meddelanden i appens chattflöde.
- Säkerhetsnummer/QR-verifiering och hantering av ändrade identiteter.
- Testa två separata enheter, inklusive omstart och återställning.
- Slutligt Android-releasebygge och APK.

## Säkerhetsgräns
Det här är ännu inte fungerande E2EE-meddelanden. Det finns ingen sessionshantering, ingen autentiserad nyckelkatalog och inga meddelanden krypteras/dekrypteras i användargränssnittet. Skicka inte riktiga privata meddelanden via denna fas.
