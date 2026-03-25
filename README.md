This repository is an educational reconstruction of a Collateralized Debt Position (CDP) stablecoin system. 

TBD:

TODO:
- We need to integrate a dashboard to monitor the state of the collateral and notify user when the debt is in a risky position, we need to be able to act and notify the owner of the debt about the sanity of his position
    - We need to present the state of his position (should we use an indexing?)

In the `Spotter.sol` contract
- modify the price feed mechanism and add fallback pattern