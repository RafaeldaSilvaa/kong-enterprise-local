import os

def mapear_diretorio_atual(arquivo_saida="saida.txt"):
    diretorio = os.getcwd()  # pega o diretório atual
    with open(arquivo_saida, 'w', encoding='utf-8') as saida:
        for raiz, _, arquivos in os.walk(diretorio):
            for nome_arquivo in arquivos:
                caminho_arquivo = os.path.join(raiz, nome_arquivo)
                try:
                    with open(caminho_arquivo, 'r', encoding='utf-8') as f:
                        conteudo = f.read()
                        saida.write(f"--- Início do arquivo: {caminho_arquivo} ---\n")
                        saida.write(conteudo)
                        saida.write(f"\n--- Fim do arquivo: {caminho_arquivo} ---\n\n")
                except Exception as e:
                    saida.write(f"Não foi possível ler {caminho_arquivo}: {e}\n\n")

# Exemplo de uso:
mapear_diretorio_atual("saida.txt")
