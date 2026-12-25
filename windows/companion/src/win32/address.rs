use std::{net::Ipv4Addr, ptr};

use windows::Win32::{
    NetworkManagement::{
        IpHelper::{
            GAA_FLAG_INCLUDE_GATEWAYS, GAA_FLAG_SKIP_ANYCAST, GAA_FLAG_SKIP_DNS_SERVER,
            GAA_FLAG_SKIP_MULTICAST, GetAdaptersAddresses, IF_TYPE_ETHERNET_CSMACD,
            IF_TYPE_IEEE80211, IP_ADAPTER_ADDRESSES_LH,
        },
        Ndis::IfOperStatusUp,
    },
    Networking::WinSock::{AF_INET, SOCKADDR_IN, SOCKET_ADDRESS},
};

use crate::win32_parts::{Connection, best_address};

/// Where phones on the same Wi-Fi or cable network can reach this PC.
pub fn current() -> Option<Ipv4Addr> {
    best_address(&connections())
}

fn connections() -> Vec<Connection> {
    // Microsoft recommends to start with 15 KB. The size grows when that isn't enough.
    let mut size: u32 = 15 * 1024;
    let mut buffer: Vec<u64> = vec![];
    for _ in 0..3 {
        // Numbers of 8 bytes, because the list needs that alignment.
        buffer.resize((size as usize).div_ceil(8), 0);
        // SAFETY: The buffer has at least `size` bytes, and Windows writes no more than that.
        let error = unsafe {
            GetAdaptersAddresses(
                AF_INET.0.into(),
                GAA_FLAG_INCLUDE_GATEWAYS
                    | GAA_FLAG_SKIP_ANYCAST
                    | GAA_FLAG_SKIP_MULTICAST
                    | GAA_FLAG_SKIP_DNS_SERVER,
                None,
                Some(buffer.as_mut_ptr().cast()),
                &mut size,
            )
        };
        if error == 0 {
            // SAFETY: Windows filled the buffer, and it stays until the end of the call.
            return unsafe { read(buffer.as_ptr().cast()) };
        }
    }
    vec![]
}

/// # Safety
///
/// `adapter` must be the start of a list from `GetAdaptersAddresses`.
unsafe fn read(mut adapter: *const IP_ADAPTER_ADDRESSES_LH) -> Vec<Connection> {
    let mut connections = vec![];
    // SAFETY: Every pointer in the list leads to a valid part of it or is null.
    unsafe {
        while let Some(item) = adapter.as_ref() {
            adapter = item.Next;
            if item.OperStatus != IfOperStatusUp {
                continue;
            }
            let mut address = item.FirstUnicastAddress.cast_const();
            while let Some(own) = address.as_ref() {
                address = own.Next;
                if let Some(address) = ipv4(own.Address) {
                    connections.push(Connection {
                        is_local_network: matches!(
                            item.IfType,
                            IF_TYPE_ETHERNET_CSMACD | IF_TYPE_IEEE80211
                        ),
                        has_router: !item.FirstGatewayAddress.is_null(),
                        metric: item.Ipv4Metric,
                        address,
                    });
                }
            }
        }
    }
    connections
}

/// # Safety
///
/// `address` must come from a list from `GetAdaptersAddresses`.
unsafe fn ipv4(address: SOCKET_ADDRESS) -> Option<Ipv4Addr> {
    // SAFETY: It points to a complete address of the family it names.
    unsafe {
        let family = address.lpSockaddr.as_ref()?.sa_family;
        (family == AF_INET).then(|| {
            let address: SOCKADDR_IN = ptr::read_unaligned(address.lpSockaddr.cast());
            Ipv4Addr::from(address.sin_addr.S_un.S_addr.to_ne_bytes())
        })
    }
}
