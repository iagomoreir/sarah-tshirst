# Sarah Nani Créations

Site de T-shirts personnalisés (DTF / sublimation) com **bon de commande em massa**
e painel para organizar os pedidos. React 19 + Vite + Supabase + `motion`.

- Site: https://sarahcreations.i7dev.com.br (Cloudflare Workers, `wrangler.jsonc`;
  deploy pelo Workers Builds da Cloudflare, ligado a este repositório)
- `/` vitrine (francês): técnicas, preços, opções, modelos
- `/commande` bon de commande: uma linha por pessoa (grade, nome, modelo, técnica,
  tamanho, cor, quantidade, opções +1€, observações). Aceita **colar direto do Excel**
  (com ou sem cabeçalho; sem cabeçalho segue a ordem da planilha da Sarah). Rascunho
  salvo no navegador. Ao enviar, o pedido é gravado e o cliente manda o resumo no WhatsApp.
- `/painel/devis`: todo pedido (site ou painel) nasce como devis. Quatro étapes (Prix validé,
  Maquette / BAT, Liste des tailles, Acompte de 50 %), cada uma com data e autor gravados
  pelo banco; com as 4 validadas, vira commande automaticamente.
- Contrat: no devis, « Générer et signer le contrat » gera o PDF (assinado pela Sarah) e um link
  `/signer/<token>` para o cliente, que assina desenhando e confirmando um código enviado por
  e-mail. A assinatura marca « Prix validé ». Qualquer pessoa confere um PDF em `/verifier`.
- Aviso por e-mail para a Sarah a cada devis novo do site (resumo por modelo e tamanho, botão que
  abre o devis). E-mail em `sarah.settings.notify_email`.
- « Modifier les lignes » no detalhe do devis ou da commande (cliente mudou cor, nome, quantidade...):
  preço recalculado pelo banco, nova révision, « Prix validé » volta a zero e o cliente assina o novo
  contrato; uma commande ainda não entregue volta a devis e vira commande de novo com as 4 étapes.
- Visuels: no bon de commande o cliente anexa as artes (até 20, 50 Mo cada), com guia de qualidade
  e nota na hora (vectoriel / excelente / correta / pequena demais pela resolução no tamanho de
  impressão). O navegador gera uma miniatura leve que fica para sempre; o original vai para o bucket
  privado `sarah-visuels` e é apagado 30 dias depois de « Livrée » (ou « Annulée »), salvo se a Sarah
  o guardar na **Bibliothèque** (`/painel/bibliotheque`, logos e insignes recorrentes). A limpeza roda
  ao abrir o painel (o Storage só apaga pela API).
- `/painel` (login): Pedidos em quadro (Novo, Em produção, Pronto, Entregue), detalhe
  com resumo de produção por tamanho, exportação CSV (Excel) e impressão; Novo pedido
  (a Sarah lança pedidos recebidos em papel); Modelos e opções; Cadastro (só webmaster).
- Inscrição: "Créer un compte" no login do painel. A conta nasce sem acesso e vira uma
  demanda em "Demandes en attente" (aba Utilisateurs); o webmaster valida (escolhendo
  Boutique ou Webmaster) ou recusa. Conta de outro microprojeto pede acesso ao entrar.

Os preços são sempre recalculados no banco (`sarah.create_order` em `supabase/migrations/`); o que o
navegador mostra é só prévia.

## Configurar

O banco é o **projeto Supabase compartilhado de microprojetos**; tudo da Sarah
fica no schema `sarah` (regras em `docs/banco-compartilhado.md`).

1. Aplicar as migrações de `supabase/migrations/` em ordem (`..._core.sql`,
   depois `..._sarah.sql`). Já criam os produtos, opções e o bucket de fotos.
2. Expor o schema: Project Settings > Data API > Exposed schemas > adicionar `sarah`.
3. `supabase functions deploy sarah-create-user` (aba Utilisateurs).
4. Webmaster: criar o usuário em Authentication > Users e registrá-lo em
   `core.admins` (vale para todos os microprojetos). A conta da Sarah é criada
   pelo painel.
5. Deploy: Workers Builds (Cloudflare > Workers & Pages > `sarah-tshirst` > Settings >
   Builds) ligado a este repositório; build `npm run build`, deploy `npx wrangler deploy`.
   Nenhum secret no GitHub. O `ci.yml` só roda lint + build nos PRs.
6. Contratos: `supabase functions deploy sarah-contrat --no-verify-jwt`; secrets da função
   `SMTP_HOST=smtp.hostinger.com`, `SMTP_PORT=465`, `SMTP_USER`, `SMTP_PASS`, `SMTP_FROM`.
   A chave Ed25519 é gerada pela própria função e guardada no Vault (migração `..._signing_key`).
7. Auth > URL Configuration > Redirect URLs: adicionar
   `https://sarahcreations.i7dev.com.br/painel/login` (link de confirmação do e-mail
   da inscrição).
8. DNS: não pode existir registro para `sarahcreations` na zona `i7dev.com.br`; o
   deploy cria o domínio e o certificado (`custom_domain` no `wrangler.jsonc`).

## Rodar local

```bash
cp .env.example .env.local   # preencher Supabase
npm install
npm run dev
```

Checks: `npm run lint`, `npm run build`.
