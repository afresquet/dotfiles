# The flake update skips this commit pin. Update the revision and hash together.
{ python3Packages, fetchFromGitHub, ... }:
python3Packages.buildPythonApplication {
  pname = "fuck-data-brokers";
  version = "1.0.0-unstable-2026-12-15";
  pyproject = true;

  src = fetchFromGitHub {
    owner = "gary23w";
    repo = "f-ck_data_brokers";
    rev = "9c06775585f5b1c1fdff1f64e4991f15b0d70b0f";
    hash = "sha256-Q6xNY2AnM9FxTgeMePbSGDo76xG+/xGfrJ2VfCiH/M4=";
  };

  build-system = with python3Packages; [
    hatchling
    hatch-fancy-pypi-readme
  ];

  pythonImportsCheck = [ "fuck_data_brokers" ];

  meta.mainProgram = "fuck-data-brokers";
}
