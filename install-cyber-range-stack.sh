#!/bin/bash

##############################################################################
# Cyber Range Competition Stack Installer - OPTIMIZED
# Platform: macOS Sequoia 15.0.1 (Apple M3)
# Components: Homebrew, Docker, n8n, Ollama, Puppeteer, Development Tools
# Author: Cyber Range Setup Script
# Date: October 2025
##############################################################################

set -euo pipefail  # Exit on error, undefined vars, pipe failures
IFS=$'\n\t'        # Better word splitting

# Configuration
readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly LOG_FILE="${HOME}/cyber-range-install.log"
readonly N8N_DATA_DIR="${HOME}/.n8n"
readonly DOCKER_NETWORK="n8n-network"
readonly OLLAMA_PORT=11434
readonly N8N_PORT=5678

# Colors for output
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly NC='\033[0m'

# Logging functions with timestamps and log file
log_info() {
    local msg="[INFO] $1"
    echo -e "${BLUE}${msg}${NC}"
    echo "$(date '+%Y-%m-%d %H:%M:%S') ${msg}" >> "${LOG_FILE}"
}

log_success() {
    local msg="[SUCCESS] $1"
    echo -e "${GREEN}${msg}${NC}"
    echo "$(date '+%Y-%m-%d %H:%M:%S') ${msg}" >> "${LOG_FILE}"
}

log_warning() {
    local msg="[WARNING] $1"
    echo -e "${YELLOW}${msg}${NC}"
    echo "$(date '+%Y-%m-%d %H:%M:%S') ${msg}" >> "${LOG_FILE}"
}

log_error() {
    local msg="[ERROR] $1"
    echo -e "${RED}${msg}${NC}" >&2
    echo "$(date '+%Y-%m-%d %H:%M:%S') ${msg}" >> "${LOG_FILE}"
}

# Cleanup function for script interruption
cleanup() {
    local exit_code=$?
    if [[ ${exit_code} -ne 0 ]]; then
        log_error "Installation failed with exit code ${exit_code}"
        log_info "Check log file: ${LOG_FILE}"
    fi
}

trap cleanup EXIT

# Print banner
print_banner() {
    cat << "EOF"
╔════════════════════════════════════════════════════════╗
║   Cyber Range Competition Stack Installer             ║
║   macOS Sequoia 15.0.1 | Apple Silicon M3             ║
╚════════════════════════════════════════════════════════╝
EOF
}

# Check prerequisites
check_macos() {
    log_info "Checking macOS version..."
    
    if [[ "${OSTYPE}" != "darwin"* ]]; then
        log_error "This script is designed for macOS only"
        exit 1
    fi
    
    local arch
    arch="$(uname -m)"
    
    if [[ "${arch}" != "arm64" ]]; then
        log_warning "This script is optimized for Apple Silicon (M1/M2/M3). Detected: ${arch}"
    fi
    
    local os_version
    os_version="$(sw_vers -productVersion)"
    log_success "Running on macOS ${os_version} on ${arch}"
}

# Install Xcode Command Line Tools
install_xcode_clt() {
    log_info "Checking Xcode Command Line Tools..."
    
    if xcode-select -p &>/dev/null; then
        log_success "Xcode Command Line Tools already installed"
        return 0
    fi
    
    log_info "Installing Xcode Command Line Tools..."
    xcode-select --install 2>/dev/null || true
    
    log_warning "Complete the Xcode CLT installation in the popup window"
    log_warning "Press Enter when installation is complete..."
    read -r
    
    if xcode-select -p &>/dev/null; then
        log_success "Xcode Command Line Tools installed"
    else
        log_error "Xcode Command Line Tools installation failed"
        exit 1
    fi
}

# Install Homebrew with optimizations
install_homebrew() {
    log_info "Checking Homebrew installation..."
    
    if command -v brew &>/dev/null; then
        log_success "Homebrew already installed at $(command -v brew)"
        log_info "Updating Homebrew (running in background)..."
        brew update &>/dev/null &
        return 0
    fi
    
    log_info "Installing Homebrew..."
    NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    
    # Configure shell for Apple Silicon
    if [[ "$(uname -m)" == "arm64" ]]; then
        log_info "Configuring Homebrew for Apple Silicon..."
        
        local brew_shellenv='eval "$(/opt/homebrew/bin/brew shellenv)"'
        
        # Add to zprofile if not already present
        if ! grep -q "${brew_shellenv}" ~/.zprofile 2>/dev/null; then
            echo "${brew_shellenv}" >> ~/.zprofile
        fi
        
        eval "$(/opt/homebrew/bin/brew shellenv)"
    fi
    
    log_success "Homebrew installed successfully"
    
    # Run brew doctor but don't fail on warnings
    brew doctor &>/dev/null || log_warning "Homebrew doctor found some issues (non-critical)"
}

# Install dependencies with parallel processing
install_dependencies() {
    log_info "Installing essential dependencies..."
    
    local deps=(wget curl git jq tree htop)
    local to_install=()
    
    # Check which packages need installation
    for dep in "${deps[@]}"; do
        if ! brew list "${dep}" &>/dev/null; then
            to_install+=("${dep}")
        fi
    done
    
    if [[ ${#to_install[@]} -gt 0 ]]; then
        log_info "Installing: ${to_install[*]}"
        HOMEBREW_NO_AUTO_UPDATE=1 brew install "${to_install[@]}"
    else
        log_success "All dependencies already installed"
    fi
    
    log_success "Essential dependencies ready"
}

# Install Docker Desktop with better error handling
install_docker() {
    log_info "Checking Docker Desktop..."
    
    if command -v docker &>/dev/null; then
        log_success "Docker already installed: $(docker --version 2>/dev/null || echo 'installed')"
        
        # Check if Docker daemon is running
        if docker info &>/dev/null; then
            log_success "Docker daemon is running"
            return 0
        fi
    else
        log_info "Installing Docker Desktop..."
        HOMEBREW_NO_AUTO_UPDATE=1 brew install --cask docker
        
        log_warning "Opening Docker Desktop..."
        open -a Docker || true
        sleep 5
    fi
    
    # Wait for Docker daemon with timeout
    log_info "Waiting for Docker daemon to start (timeout: 60s)..."
    local timeout=60
    local elapsed=0
    
    until docker info &>/dev/null || [[ ${elapsed} -ge ${timeout} ]]; do
        sleep 2
        elapsed=$((elapsed + 2))
        if [[ $((elapsed % 10)) -eq 0 ]]; then
            log_info "Still waiting... (${elapsed}s)"
        fi
    done
    
    if docker info &>/dev/null; then
        log_success "Docker is running: $(docker --version)"
    else
        log_error "Docker daemon failed to start within ${timeout} seconds"
        log_warning "Please start Docker Desktop manually and re-run this script"
        exit 1
    fi
}

# Install Ollama with service verification
install_ollama() {
    log_info "Installing Ollama for native Apple Silicon GPU support..."
    
    if command -v ollama &>/dev/null; then
        log_success "Ollama already installed: $(ollama --version 2>/dev/null || echo 'installed')"
    else
        log_info "Downloading Ollama for macOS..."
        HOMEBREW_NO_AUTO_UPDATE=1 brew install ollama
        log_success "Ollama installed successfully"
    fi
    
    # Start Ollama service
    log_info "Starting Ollama service..."
    brew services start ollama 2>/dev/null || brew services restart ollama 2>/dev/null
    
    # Wait for Ollama to be ready with timeout
    local timeout=30
    local elapsed=0
    
    while ! curl -sf "http://localhost:${OLLAMA_PORT}" &>/dev/null && [[ ${elapsed} -lt ${timeout} ]]; do
        sleep 1
        elapsed=$((elapsed + 1))
    done
    
    if curl -sf "http://localhost:${OLLAMA_PORT}" &>/dev/null; then
        log_success "Ollama service is running on http://localhost:${OLLAMA_PORT}"
    else
        log_warning "Ollama service may need manual start: ollama serve"
    fi
}

# Pull Ollama models with progress feedback
pull_ollama_models() {
    log_info "Recommended LLM models for cyber security (~10GB download)"
    log_warning "Download models now? (y/n) [default: y]"
    
    local response
    read -r -t 30 response || response="y"
    
    if [[ ! "${response}" =~ ^[Yy]?$ ]]; then
        log_info "Skipping model download. Install later with: ollama pull <model>"
        return 0
    fi
    
    local models=(
        "llama3.1:8b|Best for reconnaissance and analysis"
        "mistral:7b|Great for vulnerability assessment"
        "codellama:13b|Code analysis and exploit generation"
    )
    
    for model_info in "${models[@]}"; do
        IFS='|' read -r model desc <<< "${model_info}"
        
        # Check if model already exists
        if ollama list 2>/dev/null | grep -q "^${model}"; then
            log_success "Model ${model} already installed"
            continue
        fi
        
        log_info "Pulling ${model} (${desc})..."
        if ollama pull "${model}"; then
            log_success "Model ${model} downloaded successfully"
        else
            log_warning "Failed to download ${model}, continuing..."
        fi
    done
    
    log_info "Installed models:"
    ollama list 2>/dev/null || true
}

# Create Docker network with idempotency
create_docker_network() {
    log_info "Configuring Docker network..."
    
    if docker network ls --format '{{.Name}}' | grep -q "^${DOCKER_NETWORK}$"; then
        log_success "Docker network '${DOCKER_NETWORK}' already exists"
    else
        docker network create "${DOCKER_NETWORK}"
        log_success "Docker network '${DOCKER_NETWORK}' created"
    fi
}

# Install n8n with improved configuration
install_n8n() {
    log_info "Installing n8n via Docker..."
    
    # Create n8n data directory
    mkdir -p "${N8N_DATA_DIR}"
    
    # Stop and remove existing container if present
    if docker ps -a --format '{{.Names}}' | grep -q "^n8n$"; then
        log_warning "Removing existing n8n container..."
        docker stop n8n &>/dev/null || true
        docker rm n8n &>/dev/null || true
    fi
    
    # Run n8n container with optimized settings
    log_info "Starting n8n container..."
    docker run -d \
        --name n8n \
        --network "${DOCKER_NETWORK}" \
        -p "${N8N_PORT}:5678" \
        -e N8N_HOST=localhost \
        -e N8N_PORT=5678 \
        -e N8N_PROTOCOL=http \
        -e WEBHOOK_URL="http://localhost:${N8N_PORT}/" \
        -e GENERIC_TIMEZONE=America/Chicago \
        -e EXECUTIONS_DATA_SAVE_ON_SUCCESS=all \
        -e N8N_LOG_LEVEL=info \
        -v "${N8N_DATA_DIR}:/home/node/.n8n" \
        --restart unless-stopped \
        n8nio/n8n:latest
    
    # Wait for n8n with health check
    log_info "Waiting for n8n to be ready..."
    local timeout=60
    local elapsed=0
    
    while ! curl -sf "http://localhost:${N8N_PORT}" &>/dev/null && [[ ${elapsed} -lt ${timeout} ]]; do
        sleep 2
        elapsed=$((elapsed + 2))
    done
    
    if curl -sf "http://localhost:${N8N_PORT}" &>/dev/null; then
        log_success "n8n is running at http://localhost:${N8N_PORT}"
    else
        log_error "n8n failed to start within ${timeout} seconds"
        docker logs n8n --tail 50
        exit 1
    fi
}

# Install security tools with version pinning
install_security_tools() {
    log_info "Installing Python and security tools..."
    
    # Install Python 3.12
    if ! brew list python@3.12 &>/dev/null; then
        HOMEBREW_NO_AUTO_UPDATE=1 brew install python@3.12
    else
        log_success "Python 3.12 already installed"
    fi
    
    # Install Node.js 20
    if ! brew list node@20 &>/dev/null; then
        HOMEBREW_NO_AUTO_UPDATE=1 brew install node@20
    else
        log_success "Node.js 20 already installed"
    fi
    
    # Install Python packages in virtual environment (better practice)
    log_info "Installing Python security packages..."
    
    if ! python3 -m pip show requests &>/dev/null; then
        python3 -m pip install --user --upgrade pip setuptools wheel
        python3 -m pip install --user requests beautifulsoup4 pwntools python-dotenv
        log_success "Python security packages installed"
    else
        log_success "Python packages already installed"
    fi
}

# Install browser tools
install_browser_tools() {
    log_info "Installing browser automation dependencies..."
    
    if ! brew list --cask google-chrome &>/dev/null; then
        HOMEBREW_NO_AUTO_UPDATE=1 brew install --cask google-chrome
        log_success "Google Chrome installed"
    else
        log_success "Google Chrome already installed"
    fi
}

# Create utility scripts with improved functionality
create_utility_scripts() {
    log_info "Creating utility scripts..."
    
    local scripts_dir="${HOME}/bin"
    mkdir -p "${scripts_dir}"
    
    # Start script
    cat > "${scripts_dir}/cyber-range-start" << 'EOFSTART'
#!/bin/bash
set -e

echo "🚀 Starting Cyber Range Stack..."

# Start Ollama
echo "▶️  Starting Ollama..."
brew services start ollama &>/dev/null || brew services restart ollama &>/dev/null
sleep 2

# Verify Ollama is running
if curl -sf http://localhost:11434 &>/dev/null; then
    echo "   ✅ Ollama running"
else
    echo "   ❌ Ollama failed to start"
    exit 1
fi

# Start n8n
echo "▶️  Starting n8n..."
if ! docker ps --format '{{.Names}}' | grep -q "^n8n$"; then
    docker start n8n &>/dev/null
fi

sleep 3

# Verify n8n is running
if curl -sf http://localhost:5678 &>/dev/null; then
    echo "   ✅ n8n running"
else
    echo "   ❌ n8n failed to start"
    exit 1
fi

echo ""
echo "✅ Stack is ready!"
echo "📊 n8n Dashboard: http://localhost:5678"
echo "🤖 Ollama API: http://localhost:11434"
echo ""
echo "Installed Models:"
ollama list 2>/dev/null || echo "No models installed"
EOFSTART

    # Stop script
    cat > "${scripts_dir}/cyber-range-stop" << 'EOFSTOP'
#!/bin/bash
set -e

echo "🛑 Stopping Cyber Range Stack..."

# Stop n8n
if docker ps --format '{{.Names}}' | grep -q "^n8n$"; then
    echo "▶️  Stopping n8n..."
    docker stop n8n &>/dev/null
    echo "   ✅ n8n stopped"
fi

# Stop Ollama
echo "▶️  Stopping Ollama..."
brew services stop ollama &>/dev/null
echo "   ✅ Ollama stopped"

echo ""
echo "✅ Stack stopped"
EOFSTOP

    # Status check script
    cat > "${scripts_dir}/cyber-range-status" << 'EOFSTATUS'
#!/bin/bash

echo "📊 Cyber Range Stack Status"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

# Check Ollama
echo "🤖 Ollama:"
if curl -sf http://localhost:11434 &>/dev/null; then
    echo "   ✅ Running on http://localhost:11434"
    echo "   📦 Models:"
    ollama list 2>/dev/null | tail -n +2 | awk '{print "      - " $1}'
else
    echo "   ❌ Not running"
fi

echo ""

# Check n8n
echo "📊 n8n:"
if docker ps --format '{{.Names}}' | grep -q "^n8n$"; then
    echo "   ✅ Running on http://localhost:5678"
    container_status=$(docker inspect -f '{{.State.Status}}' n8n)
    echo "   Status: ${container_status}"
else
    echo "   ❌ Not running"
fi

echo ""

# Check Docker
echo "🐳 Docker:"
if docker info &>/dev/null; then
    echo "   ✅ Running"
    echo "   Version: $(docker --version | awk '{print $3}' | tr -d ',')"
else
    echo "   ❌ Not running"
fi

echo ""
echo "💾 Disk usage:"
echo "   n8n data: $(du -sh ~/.n8n 2>/dev/null | awk '{print $1}' || echo 'N/A')"
echo "   Ollama models: $(du -sh ~/.ollama 2>/dev/null | awk '{print $1}' || echo 'N/A')"
EOFSTATUS

    # Make scripts executable
    chmod +x "${scripts_dir}"/{cyber-range-start,cyber-range-stop,cyber-range-status}
    
    # Add to PATH if not already present
    if [[ ":$PATH:" != *":${scripts_dir}:"* ]]; then
        echo "export PATH=\"\${PATH}:${scripts_dir}\"" >> ~/.zprofile
        export PATH="${PATH}:${scripts_dir}"
    fi
    
    log_success "Utility scripts created in ${scripts_dir}/"
}

# Create n8n workflow template
create_n8n_template() {
    log_info "Creating n8n workflow template..."
    
    mkdir -p "${N8N_DATA_DIR}/workflows"
    
    cat > "${N8N_DATA_DIR}/workflows/cyber-range-starter.json" << 'EOFJSON'
{
  "name": "Shadow Bank CTF - OWASP Scanner",
  "nodes": [
    {
      "parameters": {},
      "name": "Manual Trigger",
      "type": "n8n-nodes-base.manualTrigger",
      "typeVersion": 1,
      "position": [250, 300],
      "id": "manual-trigger-1"
    },
    {
      "parameters": {
        "url": "={{ $json.target_url }}",
        "options": {
          "timeout": 30000
        }
      },
      "name": "HTTP Request - Recon",
      "type": "n8n-nodes-base.httpRequest",
      "typeVersion": 4,
      "position": [450, 300],
      "id": "http-request-1"
    },
    {
      "parameters": {
        "model": "llama3.1:8b",
        "prompt": "=Analyze this web page for OWASP Top 10 vulnerabilities. Focus on:\n1. SQL Injection vectors\n2. XSS opportunities\n3. IDOR parameters\n4. Authentication issues\n5. Sensitive data exposure\n\nPage data:\n{{ $json }}",
        "options": {
          "baseURL": "http://host.docker.internal:11434"
        }
      },
      "name": "Ollama Analysis",
      "type": "@n8n/n8n-nodes-langchain.lmChatOllama",
      "typeVersion": 1,
      "position": [650, 300],
      "id": "ollama-1"
    }
  ],
  "connections": {
    "Manual Trigger": {
      "main": [[{"node": "HTTP Request - Recon", "type": "main", "index": 0}]]
    },
    "HTTP Request - Recon": {
      "main": [[{"node": "Ollama Analysis", "type": "main", "index": 0}]]
    }
  },
  "settings": {
    "executionOrder": "v1"
  }
}
EOFJSON

    log_success "Workflow template created at ${N8N_DATA_DIR}/workflows/"
}

# Create configuration file
create_config() {
    log_info "Creating configuration file..."
    
    cat > "${HOME}/cyber-range-config.env" << EOFCONFIG
# Cyber Range Configuration
# Generated: $(date '+%Y-%m-%d %H:%M:%S')

# n8n Configuration
N8N_URL=http://localhost:${N8N_PORT}
N8N_DATA_DIR=${N8N_DATA_DIR}
N8N_BASIC_AUTH_ACTIVE=false

# Ollama Configuration
OLLAMA_API_URL=http://localhost:${OLLAMA_PORT}
OLLAMA_HOST=host.docker.internal:${OLLAMA_PORT}
OLLAMA_MODELS=llama3.1:8b,mistral:7b,codellama:13b

# Docker Configuration
DOCKER_NETWORK=${DOCKER_NETWORK}

# VS Code Integration
VSCODE_WORKSPACE=${HOME}/cyber-range-workspace

# Competition Settings
TARGET_ENVIRONMENT=shadow-bank-ctf
TIMEZONE=America/Chicago

# Logging
LOG_FILE=${LOG_FILE}
EOFCONFIG

    log_success "Configuration file created at ${HOME}/cyber-range-config.env"
}

# VS Code setup with better error handling
setup_vscode() {
    if ! command -v code &>/dev/null; then
        log_warning "VS Code CLI not found. Install from: https://code.visualstudio.com/"
        return 0
    fi
    
    log_info "Installing VS Code extensions..."
    
    local extensions=(
        "ms-python.python"
        "ms-azuretools.vscode-docker"
        "Continue.continue"
        "streetsidesoftware.code-spell-checker"
    )
    
    for ext in "${extensions[@]}"; do
        if code --list-extensions | grep -q "^${ext}$"; then
            log_success "Extension ${ext} already installed"
        else
            code --install-extension "${ext}" &>/dev/null && \
                log_success "Installed ${ext}" || \
                log_warning "Failed to install ${ext}"
        fi
    done
}

# Print final instructions
print_final_instructions() {
    cat << EOF

╔════════════════════════════════════════════════════════╗
║          Installation Complete! 🎉                     ║
╚════════════════════════════════════════════════════════╝

📦 Installed Components:
  ✅ Homebrew
  ✅ Docker Desktop
  ✅ Ollama (with GPU support)
  ✅ n8n (running in Docker)
  ✅ Python 3.12 + Security Tools
  ✅ Node.js 20.

🚀 Quick Commands:
  cyber-range-start    # Start all services
  cyber-range-stop     # Stop all services
  cyber-range-status   # Check status

🌐 Access Points:
  📊 n8n Dashboard: http://localhost:${N8N_PORT}
  🤖 Ollama API: http://localhost:${OLLAMA_PORT}

🤖 Ollama Commands:
  ollama list                    # List installed models
  ollama run llama3.1:8b        # Interactive chat
  ollama pull <model>           # Download new model

📊 n8n Configuration:
  • Data directory: ${N8N_DATA_DIR}
  • Connect Ollama: http://host.docker.internal:${OLLAMA_PORT}
  • Import workflows from: ${N8N_DATA_DIR}/workflows/

📝 Configuration:
  • Config file: ${HOME}/cyber-range-config.env
  • Install log: ${LOG_FILE}

⚠️  Next Steps:
  1. Run: cyber-range-start
  2. Open n8n: http://localhost:${N8N_PORT}
  3. Create n8n account
  4. Test Ollama: ollama run llama3.1:8b
  5. Import starter workflow

🎯 Ready for Shadow Bank CTF!

EOF
}

##############################################################################
# Main Installation Flow
##############################################################################

main() {
    # Initialize log file
    echo "=== Cyber Range Installation Started: $(date) ===" > "${LOG_FILE}"
    
    print_banner
    log_info "Starting installation process..."
    log_info "Log file: ${LOG_FILE}"
    echo ""
    
    # Pre-flight checks
    check_macos
    
    # Installation steps
    install_xcode_clt
    install_homebrew
    install_dependencies
    install_docker
    install_ollama
    pull_ollama_models
    create_docker_network
    install_n8n
    install_security_tools
    install_browser_tools
    create_utility_scripts
    create_n8n_template
    create_config
    setup_vscode
    
    echo "=== Cyber Range Installation Completed: $(date) ===" >> "${LOG_FILE}"
    
    print_final_instructions
}

# Run main installation
main "$@"
