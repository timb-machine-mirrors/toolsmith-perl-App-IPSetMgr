#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## small custom class as Net::IP cannot cope with ip/mask where
## the ip is not zero under the mask, so we tap-dance
##
#################################################################
#################################################################

package App::IPBlockMgr::Util::IP;

use Class::Accessorize::All;
use base qw(Class::Accessorize::All);

use Data::Dumper;
use Net::IP qw(:PROC);

$App::IPBlockMgr::Util::IP::Errno = undef;

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my ($self, $orig, $ip, $mask, $family, $broadcast);

    $orig = shift;
    ($ip,$mask) = ip_splitprefix( $orig );
    $family = ip_get_version( $ip );

    $MyIP::Error = Net::IP::Error();
    return undef
        if ! $family;

    $ip = ip_expand_address($ip,$family);
    $mask = ($family eq '4') ? 32 : 128
        if ! $mask;

    $broadcast = ip_bintoip( ip_last_address_bin( ip_iptobin($ip,$family), $mask, $family ),$family);

    $self = $class->SUPER::new( {
        'ip' => $orig,
        'pure_ip' => $ip,
        'mask' => $mask,
        'broadcast' => $broadcast,
        'family' => $family,
        } );

    return $self;
}

1;


#################################################################
#################################################################

__END__

=head1 NAME

B<ipblockmgr> - manage ip blocking

=head1 SYNOPSIS

ipblockmgr [options] --command cmd [parameters]


=head1 OPTIONS

=over 8

=back

=head1 VERSION

version 2.0


=cut

#################################################################
#################################################################


#################################################################
## vi: sw=4 et
#################################################################
