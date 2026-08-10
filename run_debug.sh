#!/bin/bash

# Cores para o terminal
GREEN='\033[0;32m'
CYAN='\033[0;36m'
RED='\033[0;31m'
NC='\033[0m' # No Color

echo -e "${CYAN}🔍 Buscando dispositivos conectados...${NC}"
DEVICE_LIST=$(flutter devices)

# Filtra linhas que contêm informações dos dispositivos (exclui cabeçalhos/rodapés do flutter)
DEVICES=$(echo "$DEVICE_LIST" | grep "•")

if [ -z "$DEVICES" ]; then
    echo -e "${RED}❌ Nenhum dispositivo conectado foi encontrado.${NC}"
    echo -e "Certifique-se de que a Depuração USB está ativa no celular."
    exit 1
fi

# Conta o número de dispositivos encontrados
COUNT=$(echo "$DEVICES" | wc -l)

if [ "$COUNT" -eq 1 ]; then
    # Extrai o ID do único dispositivo (segundo campo separado por •)
    DEVICE_ID=$(echo "$DEVICES" | cut -d'•' -f2 | xargs)
    DEVICE_NAME=$(echo "$DEVICES" | cut -d'•' -f1 | xargs)
    echo -e "${GREEN}🚀 Iniciando no único dispositivo: $DEVICE_NAME ($DEVICE_ID)${NC}"
    flutter run -d "$DEVICE_ID"
else
    echo -e "${CYAN}📱 Múltiplos dispositivos encontrados. Escolha onde rodar:${NC}"
    
    # Criar arrays para os nomes e IDs
    declare -a NAMES
    declare -a IDS
    
    INDEX=1
    while IFS= read -r line; do
        NAME=$(echo "$line" | cut -d'•' -f1 | xargs)
        ID=$(echo "$line" | cut -d'•' -f2 | cut -d'•' -f1 | xargs)
        NAMES[$INDEX]=$NAME
        IDS[$INDEX]=$ID
        
        # Destaca o celular físico se contiver "mobile"
        if echo "$line" | grep -q "mobile"; then
            echo -e "  ${GREEN}$INDEX) $NAME ($ID) [RECOMENDADO]${NC}"
        else
            echo "  $INDEX) $NAME ($ID)"
        fi
        
        INDEX=$((INDEX+1))
    done <<< "$DEVICES"
    
    read -p "Digite o número correspondente [padrão: 1]: " CHOICE
    CHOICE=${CHOICE:-1}
    
    TARGET_ID=${IDS[$CHOICE]}
    TARGET_NAME=${NAMES[$CHOICE]}
    
    if [ -z "$TARGET_ID" ]; then
        echo -e "${RED}❌ Opção inválida.${NC}"
        exit 1
    fi
    
    echo -e "${GREEN}🚀 Iniciando no dispositivo selecionado: $TARGET_NAME ($TARGET_ID)...${NC}"
    flutter run -d "$TARGET_ID"
fi
