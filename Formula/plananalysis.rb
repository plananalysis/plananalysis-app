class Plananalysis < Formula
  desc "Local-first AI coding-plan ROI and spend audit CLI"
  homepage "https://plananalysis.ai"
  url "https://github.com/plananalysis/plananalysis-app/releases/download/__TAG__/plananalysis-__VERSION__-macos-universal.tar.gz"
  sha256 "__SHA256__"
  license "MIT"
  version "__VERSION__"

  depends_on :macos
  depends_on macos: :sonoma

  def install
    bin.install "plananalysis"
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/plananalysis --version")
  end
end
