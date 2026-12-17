# Metrics Sport Med

Página de apresentação e demonstração da plataforma Metrics Sport Med (Medicina do Exercício e do Esporte).

- `index.html`: o Princípio (os quatro elementos), a Proposta e a demonstração.
- `app.html`: demonstração da plataforma, com pacientes e dados fictícios. Os dados ficam só na memória do navegador.
- `CNAME`: endereço próprio do site, `sportmed.nexmetrics.com.br`.

## Publicação

1. GitHub Pages: Settings → Pages → Deploy from a branch → `main` / root.
2. Domínio próprio: em Settings → Pages → Custom domain, `sportmed.nexmetrics.com.br`. Depois que o certificado ficar pronto, marcar **Enforce HTTPS**.
3. DNS no Registro.br (zona do `nexmetrics.com.br`): registro **CNAME** com nome `sportmed` apontando para `USUARIO.github.io` (o usuário do GitHub, sem o nome do repositório).
